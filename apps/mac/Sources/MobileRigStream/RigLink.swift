import CryptoKit
import Foundation
import Synchronization
@preconcurrency import Security // SecIdentity and SecCertificate are immutable, but not marked so

/// The direct link to `mobilerigd`: mutual TLS 1.3, this Mac's key on one side and the certificate
/// pinned at pairing on the other. This Mac's own `mobilerigd` is reached the same way, on
/// loopback with keys of its own (LocalServer.swift).
public struct RigLink: Sendable {
    public enum Problem: LocalizedError {
        case badName(String)
        case notPaired(String)
        case badIdentity
        case noAddress(String)
        case otherVersion(String)

        public var errorDescription: String? {
            switch self {
            case .badName(let rig): "“\(rig)” is not a rig name."
            case .notPaired(let rig): "This Mac is not paired with \(rig) yet."
            case .badIdentity: "This Mac's identity in ~/.mobilerig can't be read. Pair it again."
            case .noAddress(let rig): "\(rig) needs a HostName in ~/.ssh/config that is an IPv4 address or a name. Pairing writes one."
            case .otherVersion(let rig): "\(rig) runs another version of MobileRig. Update the app on both Macs, then press Check again on the rig."
            }
        }
    }

    /// The wire contract's version, as server/Sources/Server/Daemon/Wire.swift has it.
    static let protocolVersion = 1
    /// mobilerigd's port on the rig.
    private static let port = 7412
    /// The rig sends at most 500 lines of 1000 characters at once.
    private static let maxLogBytes = 1024 * 1024

    public let rig: String
    private let host: String
    private let port: Int
    /// This Mac's name on the rig.
    public let callsign: String
    private let session: URLSession
    private let tls: PinnedTLS

    /// Reads what pairing left on this Mac: the identity, the rig's certificate and its address.
    @concurrent
    /// `host`: the rig's name on Wi-Fi, in place of its address on the cable.
    public static func paired(with rig: String, wireless host: String? = nil) async throws -> RigLink {
        // The name goes into a path and onto a command line.
        guard rig.wholeMatch(of: /[A-Za-z0-9][A-Za-z0-9._\-]{0,63}/) != nil else { throw Problem.badName(rig) }
        let home = URL.homeDirectory.appending(path: ".mobilerig")
        func read(_ path: String) -> String? {
            try? String(contentsOf: home.appending(path: path), encoding: .utf8)
        }
        guard let pinned = read("rigs/\(rig).crt") else { throw Problem.notPaired(rig) }
        guard let key = read("identity.key"), let certificate = read("identity.crt") else {
            throw Problem.badIdentity
        }
        return try RigLink(
            rig: rig, host: host ?? address(of: rig), port: port,
            callsign: read("callsign")?.trimmingCharacters(in: .whitespacesAndNewlines) ?? "",
            key: key, certificate: certificate, pinned: pinned
        )
    }

    /// `key`, `certificate` and `pinned` (the rig's certificate) are PEM, as pairing writes them.
    package init(
        rig: String, host: String, port: Int, callsign: String,
        key: String, certificate: String, pinned: String
    ) throws {
        guard let own = Self.certificate(pem: certificate), let theirs = Self.certificate(pem: pinned),
            let identity = Self.identity(key: key, certificate: own)
        else { throw Problem.badIdentity }
        self.rig = rig
        self.host = host
        self.port = port
        self.callsign = callsign.isEmpty ? "primary" : callsign

        let config = URLSessionConfiguration.ephemeral
        config.tlsMinimumSupportedProtocolVersion = .TLSv13
        config.httpShouldSetCookies = false
        // The rig is next to this Mac or on its network: a system-wide proxy has no part in that.
        config.connectionProxyDictionary = [:]
        config.timeoutIntervalForRequest = 4
        tls = PinnedTLS(identity: identity, rig: theirs)
        session = URLSession(configuration: config, delegate: tls, delegateQueue: nil)
    }

    /// The rig says this name itself, over the pinned link. It also goes onto ssh's command line.
    public static func isWirelessName(_ host: String) -> Bool { host.wholeMatch(of: /[A-Za-z0-9][A-Za-z0-9\-]{0,62}\.local/) != nil }

    /// The same way to the rig, not only the same rig.
    func isSame(as other: RigLink) -> Bool { host == other.host && session === other.session }

    func streamSocket() -> URLSessionWebSocketTask {
        // It asks for the log when someone reads it. An older mobilerigd takes no notice and always sends it.
        var request = request("wss", "/v1/stream", query: "logs=0")
        // A quiet stream is watched by the pings, not by a request timeout.
        request.timeoutInterval = .infinity
        let socket = session.webSocketTask(with: request)
        socket.maximumMessageSize = VideoFrame.maxBytes
        return socket
    }

    public func devices() async throws -> RigDeviceList {
        try await answer(to: patient("/v1/devices"), as: RigDeviceList.self)
    }

    /// What can be made there. The rig may have to ask Google first.
    public func catalog() async throws -> RigCatalog {
        try await answer(to: patient("/v1/catalog"), as: RigCatalog.self, limit: 256 * 1024)
    }

    /// Answers at once; the device is among `additions` until it is there.
    public func add(_ new: RigNewDevice) async throws -> ActionReply { try await post("/v1/devices", body: JSONEncoder().encode(new)) }

    /// Also takes a failed one off the list.
    public func cancel(adding id: Int) async throws -> ActionReply { try await post("/v1/adding/\(id)/cancel") }

    public func belongings(of avd: String) async throws -> RigBelongings {
        try await answer(to: patient("/v1/devices/\(avd)/belongings"), as: RigBelongings.self)
    }

    /// A running device is shut down first, which takes a while.
    public func delete(_ avd: String, key: String) async throws -> ActionReply {
        try await post("/v1/devices/\(avd)/delete", body: JSONEncoder().encode(["key": key]), timeout: 150)
    }

    /// `withHardware`: how warm the rig is too, which starts a tool there. An older mobilerigd always says.
    public func activity(withHardware: Bool) async throws -> RigActivity {
        try await answer(to: patient("/v1/activity", query: withHardware ? nil : "hardware=0"), as: RigActivity.self)
    }

    /// For what the rig can be slow at while a simulator boots. Whether it is there at all is
    /// `reach()`'s to say, which keeps the short time.
    private func patient(_ path: String, query: String? = nil) -> URLRequest {
        var request = request("https", path, query: query)
        request.timeoutInterval = 30
        return request
    }

    public func status() async throws -> RigStatus {
        try await answer(to: request("https", "/v1/rig"), as: RigStatus.self)
    }

    public func builds() async throws -> RigBuilds {
        try await answer(to: request("https", "/v1/builds"), as: RigBuilds.self)
    }

    public func log(ofBuild id: Int, from line: Int) async throws -> RigBuildLog {
        try await answer(to: request("https", "/v1/builds/\(id)/log", query: "from=\(line)"), as: RigBuildLog.self,
            limit: Self.maxLogBytes)
    }

    public func cancel(build id: Int) async throws -> ActionReply { try await post("/v1/builds/\(id)/cancel") }

    /// Builds the copy of the project the rig has. What to run is the rig's to know, never sent.
    public func build(_ project: String, for platform: RigDevice.Platform) async throws -> ActionReply {
        try await post("/v1/builds", body: JSONEncoder().encode(["project": project, "platform": platform.rawValue]))
    }

    /// Deletes a project's finished builds on the rig.
    public func clearBuilds(of project: String) async throws -> ActionReply {
        try await post("/v1/builds/clear", body: JSONEncoder().encode(["project": project]))
    }

    /// Deletes a project from the rig: its source there and its builds.
    public func removeProject(_ project: String) async throws -> ActionReply {
        try await post("/v1/projects/remove", body: JSONEncoder().encode(["project": project]), timeout: 300)
    }

    /// Installs a passed build on one of the rig's devices and opens it.
    public func install(build id: Int, on avd: String) async throws -> ActionReply {
        try await post("/v1/builds/\(id)/install/\(avd)", timeout: 240)
    }

    /// A passed build's APK, written to `file`.
    public func download(build id: Int, to file: URL) async throws {
        var request = request("https", "/v1/builds/\(id)/artifact")
        request.timeoutInterval = 240
        let (fetched, response) = try await session.download(for: request, delegate: tls)
        defer { try? FileManager.default.removeItem(at: fetched) }
        guard (response as? HTTPURLResponse)?.statusCode == 200 else { throw URLError(.badServerResponse) }
        try FileManager.default.moveItem(at: fetched, to: file)
    }

    static func check(version: Int, of rig: String) throws {
        guard version == protocolVersion else { throw Problem.otherVersion(rig) }
    }

    /// Asks the rig something that costs it nothing, and times it. Fails when the rig speaks a
    /// version of the contract this app does not.
    public func reach() async throws -> RigReach {
        struct Hello: Decodable {
            let `protocol`: Int
            let version: String
            let wireless: String?
        }
        let asked = ContinuousClock.now
        let hello = try await answer(to: request("https", "/v1/hello"), as: Hello.self)
        try Self.check(version: hello.protocol, of: rig)
        return RigReach(isThunderbolt: tls.isOnBridge, wireless: hello.wireless.flatMap { Self.isWirelessName($0) ? $0 : nil }, ms: (ContinuousClock.now - asked) / .milliseconds(1), server: hello.version)
    }

    /// `confirmed` answers the rig's question when it is past its comfortable number of devices. `whole` boots
    /// a simulator with all of iOS, which an older mobilerigd always does.
    public func start(_ avd: String, whole: Bool = false, confirmed: Bool = false) async throws -> ActionReply {
        let query = [whole ? "whole=1" : nil, confirmed ? "confirm=1" : nil].compactMap(\.self)
        return try await act("boot", on: avd, query: query.isEmpty ? nil : query.joined(separator: "&"))
    }

    public func stop(_ avd: String) async throws -> ActionReply { try await act("stop", on: avd) }

    /// Sends an app file read from disk as it goes; `sent` hears how much has left this Mac, 0 to 1.
    public func install(
        _ file: URL, on avd: String, sent: @escaping @Sendable (Double) -> Void
    ) async throws -> ActionReply {
        var request = request("https", "/v1/devices/\(avd)/install")
        request.httpMethod = "POST"
        // Nothing moves on the line while the device installs it.
        request.timeoutInterval = 240
        let (data, _) = try await session.upload(for: request, fromFile: file, delegate: tls.telling(sent))
        guard data.count <= RigMessage.maxBytes else { throw URLError(.dataLengthExceedsMaximum) }
        return try JSONDecoder().decode(ActionReply.self, from: data)
    }

    private func act(_ action: String, on avd: String, query: String? = nil) async throws -> ActionReply {
        try await post("/v1/devices/\(avd)/\(action)", query: query)
    }

    /// An emulator takes a while to shut down cleanly.
    private func post(
        _ path: String, query: String? = nil, body: Data? = nil, timeout: TimeInterval = 60
    ) async throws -> ActionReply {
        var request = request("https", path, query: query)
        request.httpMethod = "POST"
        request.httpBody = body
        request.timeoutInterval = timeout
        // A refusal has its own status, and its reason in the same shape.
        return try await answer(to: request, as: ActionReply.self, refusals: true)
    }

    private func answer<Reply: Decodable>(
        to request: URLRequest, as type: Reply.Type, refusals: Bool = false, limit: Int = RigMessage.maxBytes
    ) async throws -> Reply {
        // Named here too: read as a stream of bytes, a request does not ask the session's delegate.
        let (bytes, response) = try await session.bytes(for: request, delegate: tls)
        guard refusals || (response as? HTTPURLResponse)?.statusCode == 200 else { throw URLError(.badServerResponse) }
        var data = Data()
        for try await byte in bytes {
            guard data.count < limit else { throw URLError(.dataLengthExceedsMaximum) }
            data.append(byte)
        }
        return try JSONDecoder().decode(Reply.self, from: data)
    }

    private func request(_ scheme: String, _ path: String, query: String? = nil) -> URLRequest {
        var url = URLComponents()
        url.scheme = scheme
        url.host = host
        url.port = port
        url.path = path
        url.query = query
        // A scheme, a host and an absolute path always make a URL.
        var request = URLRequest(url: url.url!)
        // Names this Mac in the rig's audit log.
        request.setValue(callsign, forHTTPHeaderField: "x-mobilerig-from")
        // And for the screens at the rig, what System Settings calls it.
        if url.path == "/v1/rig", let name = Host.current().localizedName?.addingPercentEncoding(withAllowedCharacters: .alphanumerics) {
            request.setValue(name, forHTTPHeaderField: "x-mobilerig-computer")
        }
        return request
    }

    // MARK: Reading what pairing wrote

    package static func certificate(pem: String) -> SecCertificate? {
        let base64 = pem.split(separator: "\n").filter { !$0.hasPrefix("-----") }.joined()
        guard let der = Data(base64Encoded: base64) else { return nil }
        return SecCertificateCreateWithData(nil, der as CFData)
    }

    /// The openssl in macOS drops a key's leading zero bytes, about one key in 256, and CryptoKit
    /// takes only all 32. Such a key is fine once the zeros are back.
    static func privateKey(pem: String) -> P256.Signing.PrivateKey? {
        if let key = try? P256.Signing.PrivateKey(pemRepresentation: pem) { return key }
        // SEC 1: a sequence (0x30, its length), version 1 (02 01 01), then the key (04, its length).
        let lines = pem.split(whereSeparator: \.isNewline).filter { !$0.hasPrefix("-----") }
        guard let der = Data(base64Encoded: lines.joined()).map(Array.init), der.count > 7, der[0] == 0x30, der[1] < 0x80,
            der[2...5].elementsEqual([2, 1, 1, 4]), case let count = Int(der[6]), (1..<32).contains(count),
            der.count >= 7 + count
        else { return nil }
        return try? P256.Signing.PrivateKey(rawRepresentation: Data(count: 32 - count) + der[7..<7 + count])
    }

    /// In this process's memory only: nothing is added to a keychain.
    package static func identity(key pem: String, certificate: SecCertificate) -> SecIdentity? {
        guard let key = privateKey(pem: pem),
            let secKey = SecKeyCreateWithData(
                key.x963Representation as CFData,
                [
                    kSecAttrKeyType: kSecAttrKeyTypeECSECPrimeRandom,
                    kSecAttrKeyClass: kSecAttrKeyClassPrivate,
                ] as CFDictionary, nil)
        else { return nil }
        return SecIdentityCreate(nil, certificate, secKey)
    }

    /// HostName in ~/.ssh/config decides which link is used (Thunderbolt or the network), so ssh is asked.
    package static func address(of rig: String) throws -> String {
        let ssh = Process()
        ssh.executableURL = URL(filePath: "/usr/bin/ssh")
        ssh.arguments = ["-G", "-o", "RequestTTY=no", rig]
        let output = Pipe()
        ssh.standardOutput = output
        ssh.standardError = FileHandle.nullDevice
        ssh.standardInput = FileHandle.nullDevice
        try ssh.run()
        let text = String(decoding: try output.fileHandleForReading.readToEnd() ?? Data(), as: UTF8.self)
        ssh.waitUntilExit()
        guard let host = text.firstMatch(of: /(?m)^hostname (\S+)$/).map({ String($0.1) }),
            host.wholeMatch(of: /[A-Za-z0-9][A-Za-z0-9.\-]*/) != nil,
            // Without an entry ssh gives the name back: fine for rig.local, not for a bare alias.
            host != rig || host.contains(".")
        else { throw Problem.noAddress(rig) }
        return host
    }
}

/// Lets a connection through only if the other end holds the pinned rig's key, and answers the
/// rig's request for a certificate with this Mac's.
private final class PinnedTLS: NSObject, URLSessionTaskDelegate {
    private let identity: SecIdentity
    private let rig: SecCertificate
    private let localAddress = Mutex<String?>(nil)
    private let sent: (@Sendable (Double) -> Void)?

    /// Thunderbolt Bridge is a bridge interface; Wi-Fi and Ethernet are not.
    var isOnBridge: Bool {
        guard let address = localAddress.withLock({ $0 }) else { return false }
        var list: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&list) == 0 else { return false }
        defer { freeifaddrs(list) }
        return sequence(first: list, next: { $0?.pointee.ifa_next }).contains { entry in
            guard let entry = entry?.pointee, let socket = entry.ifa_addr else { return false }
            var name = [CChar](repeating: 0, count: Int(NI_MAXHOST))
            guard getnameinfo(socket, socklen_t(socket.pointee.sa_len), &name, socklen_t(name.count), nil, 0, NI_NUMERICHOST) == 0
            else { return false }
            return name.withUnsafeBufferPointer { String(cString: $0.baseAddress!) } == address
                && String(cString: entry.ifa_name).hasPrefix("bridge")
        }
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didFinishCollecting metrics: URLSessionTaskMetrics) {
        guard let address = metrics.transactionMetrics.last?.localAddress else { return }
        localAddress.withLock { $0 = address }
    }

    init(identity: SecIdentity, rig: SecCertificate, sent: (@Sendable (Double) -> Void)? = nil) {
        self.identity = identity
        self.rig = rig
        self.sent = sent
    }

    /// The same checks, for one upload that reports how far it is.
    func telling(_ sent: @escaping @Sendable (Double) -> Void) -> PinnedTLS {
        PinnedTLS(identity: identity, rig: rig, sent: sent)
    }

    func urlSession(
        _ session: URLSession, task: URLSessionTask, didSendBodyData bytesSent: Int64,
        totalBytesSent: Int64, totalBytesExpectedToSend: Int64
    ) {
        guard totalBytesExpectedToSend > 0 else { return }
        sent?(Double(totalBytesSent) / Double(totalBytesExpectedToSend))
    }

    func urlSession(
        _ session: URLSession, didReceive challenge: URLAuthenticationChallenge
    ) async -> (URLSession.AuthChallengeDisposition, URLCredential?) {
        switch challenge.protectionSpace.authenticationMethod {
        case NSURLAuthenticationMethodServerTrust:
            guard let trust = challenge.protectionSpace.serverTrust, isPinnedRig(trust) else {
                return (.cancelAuthenticationChallenge, nil)
            }
            return (.useCredential, URLCredential(trust: trust))
        case NSURLAuthenticationMethodClientCertificate:
            return (.useCredential, URLCredential(identity: identity, certificates: nil, persistence: .none))
        default:
            return (.cancelAuthenticationChallenge, nil)
        }
    }

    /// The very certificate pinned at pairing, and still valid. That identifies the rig exactly,
    /// so the address is not checked against the names in it: the rig may be on a new one.
    private func isPinnedRig(_ trust: SecTrust) -> Bool {
        guard let chain = SecTrustCopyCertificateChain(trust) as? [SecCertificate], let leaf = chain.first,
            SecCertificateCopyData(leaf) as Data == SecCertificateCopyData(rig) as Data
        else { return false }
        SecTrustSetPolicies(trust, SecPolicyCreateBasicX509())
        SecTrustSetAnchorCertificates(trust, [rig] as CFArray)
        SecTrustSetAnchorCertificatesOnly(trust, true)
        return SecTrustEvaluateWithError(trust, nil)
    }
}
