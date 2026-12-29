import Foundation
import MobileRigShared

/// The Mac's side of pairing: one exchange, which gives the code to show. Nothing it hears is trusted
/// until the person has typed the code on the rig and confirmed on this Mac.
public final class MacPairing: Sendable {
    public enum Problem: LocalizedError, Equatable {
        /// Nobody listens yet: worth another try while the person opens pairing on the rig.
        case notOpen
        case closed
        case unexpected
        case changedAnswer

        public var errorDescription: String? {
            switch self {
            case .notOpen: "The rig is not open for pairing."
            case .closed: "The rig closed the connection."
            case .unexpected: "The rig sent something unexpected, so pairing stopped."
            case .changedAnswer: "The rig changed its answer partway through, so pairing stopped."
            }
        }
    }

    public let rig: PairRig
    /// The 6 digits to type on the rig.
    public let code: String
    private let line: Line

    public static func start(at host: String, port: UInt16 = UInt16(Endpoints.Port.pairing), as mac: PairMac) async throws -> MacPairing {
        let line = Line(host: host, port: port)
        do {
            try await line.send(.hello(mac))
            guard case .offer(let rig, let commit) = try await line.next(within: .seconds(10)) else { throw Problem.unexpected }
            let mine = Pairing.nonce()
            try await line.send(.nonce(mine))
            guard case .reveal(let theirs) = try await line.next(within: .seconds(10)) else { throw Problem.unexpected }
            guard Pairing.same(Pairing.commitment(mac, rig, rigNonce: theirs), commit) else { throw Problem.changedAnswer }
            return MacPairing(rig: rig, code: Pairing.code(mac, rig, macNonce: mine, rigNonce: theirs), line: line)
        } catch {
            line.close()
            throw error
        }
    }

    private init(rig: PairRig, code: String, line: Line) {
        (self.rig, self.code, self.line) = (rig, code, line)
    }

    /// How the rig says it ended. That came over a link nothing vouches for: ask the person too.
    public func result() async throws -> (ok: Bool, text: String) {
        defer { line.close() }
        guard case .result(let ok, let text) = try await line.next(within: Pairing.window + .seconds(10)) else {
            throw Problem.unexpected
        }
        return (ok, text)
    }

    public func close() { line.close() }

    /// One socket, for pairing only.
    private final class Line: Sendable {
        private let session: URLSession
        private let socket: URLSessionWebSocketTask
        /// The rig has answered once, so a failure from here on is not "not open yet".
        nonisolated(unsafe) private var hasAnswered = false

        init(host: String, port: UInt16) {
            let config = URLSessionConfiguration.ephemeral
            config.tlsMinimumSupportedProtocolVersion = .TLSv13
            config.httpShouldSetCookies = false
            config.connectionProxyDictionary = [:]
            session = URLSession(configuration: config, delegate: AnyCertificate(), delegateQueue: nil)
            socket = session.webSocketTask(with: URL(string: "wss://\(host):\(port)/v1/pair")!)
            socket.maximumMessageSize = Pairing.maxBytes
            socket.resume()
        }

        func send(_ message: PairMessage) async throws {
            do { try await socket.send(.string(message.json)) } catch { throw hasAnswered ? Problem.closed : .notOpen }
        }

        /// Only one caller at a time, and never after a failure.
        func next(within limit: Duration) async throws -> PairMessage {
            let timer = Task { [socket] in
                try await Task.sleep(for: limit)
                socket.cancel()
            }
            defer { timer.cancel() }
            let heard: URLSessionWebSocketTask.Message
            do {
                heard = try await withTaskCancellationHandler { try await socket.receive() } onCancel: { [socket] in socket.cancel() }
            } catch { throw hasAnswered ? Problem.closed : .notOpen }
            hasAnswered = true
            guard case .string(let text) = heard, let message = PairMessage(json: text) else { throw Problem.unexpected }
            return message
        }

        func close() {
            socket.cancel(with: .normalClosure, reason: nil)
            session.finishTasksAndInvalidate()
        }
    }

    /// Takes any certificate: no key is pinned yet, and the code covers every key that crosses.
    private final class AnyCertificate: NSObject, URLSessionTaskDelegate {
        func urlSession(
            _ session: URLSession, didReceive challenge: URLAuthenticationChallenge
        ) async -> (URLSession.AuthChallengeDisposition, URLCredential?) {
            guard challenge.protectionSpace.authenticationMethod == NSURLAuthenticationMethodServerTrust,
                let trust = challenge.protectionSpace.serverTrust
            else { return (.cancelAuthenticationChallenge, nil) }
            return (.useCredential, URLCredential(trust: trust))
        }
    }
}
