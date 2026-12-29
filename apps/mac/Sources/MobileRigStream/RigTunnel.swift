import Foundation
import MobileRigShared
import Network

/// A port of this Mac's that the rig's devices reach as their own localhost (docs/PROTOCOL.md, `/v1/tunnel`).
/// This Mac opens every connection, to the rig and to its own loopback, and listens nowhere.
public struct RigTunnel: Sendable {
    public enum Ending: Sendable, Equatable {
        /// The rig's words.
        case refused(String)
        /// Its mobilerigd is from before tunnels.
        case tooOld
        /// The link went, or the rig ended it.
        case lost
        /// The rig needs it no more. Only for a build's reads.
        case done
    }

    /// The rig ends a socket that is silent for 2 minutes, and hot reload can be.
    private static let pingEvery = Duration.seconds(30)
    static let pieceBytes = 64 * 1024

    let link: RigLink
    let port: Int
    /// Another one only in tests, where both ends are one Mac.
    let localPort: Int

    public init(over link: RigLink, port: Int) { self.init(over: link, port: port, localPort: port) }
    init(over link: RigLink, port: Int, localPort: Int) { (self.link, self.port, self.localPort) = (link, port, localPort) }

    /// Until the rig ends it or the task is canceled. `opened` is called when the port is there on the rig.
    @concurrent
    public func run(opened: @Sendable () async -> Void) async -> Ending {
        await Self.follow(link.tunnelSocket("/v1/tunnel", query: "port=\(port)"), opened: opened) { message in
            if message.type == "open", let id = message.connection { await carry(id) }
        }
    }

    /// What the rig says on the socket that stays open.
    struct Message: Decodable {
        let type: String
        let id: String?
        let repo: String?
        /// It goes into a path.
        var connection: String? { id.flatMap { $0.wholeMatch(of: /[0-9a-f]{32}/) != nil ? $0 : nil } }
    }

    /// Reads that socket to its end. Each message but `ready` gets a task of its own.
    static func follow(
        _ socket: URLSessionWebSocketTask, opened: @Sendable () async -> Void, _ handle: @escaping @Sendable (Message) async -> Void
    ) async -> Ending {
        await withTaskCancellationHandler {
            socket.resume()
            return await withDiscardingTaskGroup(returning: Ending.self) { group in
                group.addTask { await Self.ping(socket) }
                defer { group.cancelAll() }
                do {
                    while true {
                        guard case .string(let text) = try await socket.receive(),
                            let message = try? JSONDecoder().decode(Message.self, from: Data(text.utf8))
                        else { continue }
                        if message.type == "ready" { await opened() } else { group.addTask { await handle(message) } }
                    }
                } catch {
                    socket.cancel(with: .goingAway, reason: nil)
                    if (socket.response as? HTTPURLResponse)?.statusCode == 404 { return .tooOld }
                    if socket.closeCode == .normalClosure { return .done }
                    let reason = socket.closeReason.flatMap { String(data: $0.prefix(125), encoding: .utf8) } ?? ""
                    return socket.closeCode == .policyViolation && !reason.isEmpty ? .refused(reason) : .lost
                }
            }
        } onCancel: {
            socket.cancel(with: .goingAway, reason: nil)
        }
    }

    static func ping(_ socket: URLSessionWebSocketTask) async {
        while (try? await Task.sleep(for: pingEvery)) != nil {
            socket.sendPing { if $0 != nil { socket.cancel() } }
        }
    }

    /// One connection of a device's, to the dev server and back.
    private func carry(_ id: String) async {
        let server = await Self.connect(to: localPort)
        let socket = link.tunnelSocket("/v1/tunnel/\(id)")
        await withTaskCancellationHandler {
            socket.resume()
            guard let server else {
                // Picked up all the same: the device then hears at once that nobody is there.
                try? await socket.send(.data(Data()))
                return socket.cancel(with: .goingAway, reason: nil)
            }
            await withTaskGroup { group in
                group.addTask { await Self.ping(socket) }
                group.addTask { await Self.answers(from: server, to: socket) }
                // The rig closes the socket when both sides are done, which ends this.
                await Self.asks(from: socket, to: server)
                group.cancelAll()
                if socket.closeCode == .normalClosure { server.cancel() } else { server.forceCancel() }
                socket.cancel(with: .goingAway, reason: nil)
            }
        } onCancel: {
            socket.cancel(with: .goingAway, reason: nil)
            server?.forceCancel()
        }
    }

    /// Each piece waits for the one before, so neither side runs ahead of the other.
    private static func asks(from socket: URLSessionWebSocketTask, to server: NWConnection) async {
        while case .data(let data)? = try? await socket.receive() {
            let isLast = data.isEmpty
            let sent = await withCheckedContinuation { done in
                server.send(
                    content: isLast ? nil : data, contentContext: isLast ? .finalMessage : .defaultMessage, isComplete: isLast,
                    completion: .contentProcessed { done.resume(returning: $0 == nil) })
            }
            guard sent else { return }
        }
    }

    private static func answers(from server: NWConnection, to socket: URLSessionWebSocketTask) async {
        while true {
            let (data, isOver, failed) = await withCheckedContinuation { done in
                server.receive(minimumIncompleteLength: 1, maximumLength: pieceBytes) { data, _, isComplete, error in
                    done.resume(returning: (data ?? Data(), isComplete, error != nil))
                }
            }
            do {
                if !data.isEmpty { try await socket.send(.data(data)) }
                if failed { return socket.cancel(with: .internalServerError, reason: nil) }
                if isOver { return try await socket.send(.data(Data())) }
            } catch { return socket.cancel() }
        }
    }

    /// Loopback only, by either address: a dev server on `localhost` may have just one of them.
    private static func connect(to port: Int) async -> NWConnection? {
        for host in [Endpoints.Address.loopback, Endpoints.Address.loopback6] {
            let tcp = NWProtocolTCP.Options()
            tcp.noDelay = true
            tcp.connectionTimeout = 5
            let connection = NWConnection(
                host: NWEndpoint.Host(host), port: NWEndpoint.Port(integerLiteral: UInt16(port)), using: NWParameters(tls: nil, tcp: tcp))
            let states = AsyncStream<Bool> { found in
                connection.stateUpdateHandler = { state in
                    switch state {
                    case .ready: found.yield(true)
                    // Nobody listens. Left alone it would wait for someone to.
                    case .waiting, .failed, .cancelled: found.yield(false)
                    default: break
                    }
                }
            }
            connection.start(queue: DispatchQueue(label: "mobilerig.tunnel"))
            for await isReady in states {
                if isReady { return connection }
                break
            }
            connection.forceCancel()
        }
        return nil
    }
}
