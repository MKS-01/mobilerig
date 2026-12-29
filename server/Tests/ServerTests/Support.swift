// Stand-ins shared by the tests: throwaway identities, a pinned client, a fake rig of devices and a
// viewer that only remembers what it was sent.
import Foundation
import MobileRigShared
import Network
import Security
import Synchronization

@testable import Server

func temporaryFolder() -> String {
    let path = FileManager.default.temporaryDirectory.appending(path: "mobilerigd-\(UUID().uuidString)").path
    try! FileManager.default.createDirectory(atPath: path, withIntermediateDirectories: true)
    // The real path, as the server compares and matches them.
    return URL(filePath: path).resolvingSymlinksInPath().path
}

func write(_ text: String, to path: String, executable: Bool = false) {
    try! FileManager.default.createDirectory(atPath: (path as NSString).deletingLastPathComponent, withIntermediateDirectories: true)
    try! Data(text.utf8).write(to: URL(filePath: path))
    if executable { try! FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: path) }
}

/// Waits for something done on another thread.
@discardableResult
func eventually(_ seconds: TimeInterval = 5, _ check: () -> Bool) -> Bool { waitFor(seconds, every: 0.02, check) }

struct TestIdentity: Sendable {
    var key: String
    var certificate: String

    static func make(_ name: String) -> TestIdentity {
        let folder = temporaryFolder()
        defer { try? FileManager.default.removeItem(atPath: folder) }
        // The same two steps as the app's RigTrust.identityScript.
        _ = Child.run(["/usr/bin/openssl", "ecparam", "-name", "prime256v1", "-genkey", "-noout", "-out", "\(folder)/key"])
        _ = Child.run(["/usr/bin/openssl", "req", "-new", "-x509", "-key", "\(folder)/key", "-out", "\(folder)/crt", "-days", "2", "-subj", "/CN=\(name)"])
        return TestIdentity(
            key: try! String(contentsOfFile: "\(folder)/key", encoding: .utf8),
            certificate: try! String(contentsOfFile: "\(folder)/crt", encoding: .utf8))
    }
}

let rigIdentity = TestIdentity.make("rig-alpha")
let macIdentity = TestIdentity.make("alpha")
let strangerIdentity = TestIdentity.make("bravo")

func testTrust(peers: [String] = [macIdentity.certificate]) -> Trust {
    try! Trust(key: rigIdentity.key, certificate: rigIdentity.certificate, peers: peers)
}

/// One request over a connection of its own; nil when nothing came back.
func exchange(
    host: String = "127.0.0.1", port: Int, as identity: TestIdentity?, tls: Bool = true, version: tls_protocol_version_t = .TLSv13, _ request: Data
) -> String? {
    var parameters = NWParameters.tcp
    if tls {
        let options = NWProtocolTLS.Options()
        let security = options.securityProtocolOptions
        sec_protocol_options_set_min_tls_protocol_version(security, version)
        sec_protocol_options_set_max_tls_protocol_version(security, version)
        if let identity {
            sec_protocol_options_set_local_identity(
                security, sec_identity_create(Keys.identity(key: identity.key, certificate: identity.certificate)!)!)
        }
        let pinned = Keys.der(pem: rigIdentity.certificate)!
        sec_protocol_options_set_verify_block(
            security,
            { _, trust, answer in
                let chain = SecTrustCopyCertificateChain(sec_trust_copy_ref(trust).takeRetainedValue()) as? [SecCertificate]
                answer(chain?.first.map { SecCertificateCopyData($0) as Data } == pinned)
            }, DispatchQueue.global())
        parameters = NWParameters(tls: options)
    }
    let connection = NWConnection(host: NWEndpoint.Host(host), port: NWEndpoint.Port(integerLiteral: UInt16(port)), using: parameters)
    let done = DispatchSemaphore(value: 0)
    let lock = NSLock()
    var reply = Data()
    @Sendable func receive() {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 65536) { data, _, isComplete, error in
            lock.withLock { reply.append(data ?? Data()) }
            if isComplete || error != nil { done.signal() } else { receive() }
        }
    }
    connection.stateUpdateHandler = { state in
        switch state {
        case .ready:
            connection.send(content: request, completion: .contentProcessed { _ in })
            receive()
        case .failed, .waiting: done.signal()
        default: break
        }
    }
    connection.start(queue: DispatchQueue(label: "test.client"))
    _ = done.wait(timeout: .now() + 5)
    connection.cancel()
    return lock.withLock { reply.isEmpty ? nil : String(decoding: reply, as: UTF8.self) }
}

/// A bare TCP connection that says nothing.
func openSocket(_ port: Int) -> Int32 {
    let fd = socket(AF_INET, SOCK_STREAM, 0)
    var address = sockaddr_in()
    address.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
    address.sin_family = sa_family_t(AF_INET)
    address.sin_port = UInt16(port).bigEndian
    address.sin_addr.s_addr = inet_addr("127.0.0.1")
    _ = withUnsafePointer(to: &address) {
        $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { connect(fd, $0, socklen_t(MemoryLayout<sockaddr_in>.size)) }
    }
    return fd
}

/// A Mac's WebSocket, by URLSession as in the app. Each call waits.
final class MacSocket: NSObject, URLSessionDelegate, @unchecked Sendable {
    private var session: URLSession!
    private var task: URLSessionWebSocketTask!

    init(_ path: String, port: Int, as identity: TestIdentity = macIdentity, from name: String = "alpha") {
        self.identity = identity
        super.init()
        let config = URLSessionConfiguration.ephemeral
        config.tlsMinimumSupportedProtocolVersion = .TLSv13
        session = URLSession(configuration: config, delegate: self, delegateQueue: nil)
        var request = URLRequest(url: URL(string: "wss://127.0.0.1:\(port)\(path)")!)
        request.setValue(name, forHTTPHeaderField: "x-mobilerig-from")
        task = session.webSocketTask(with: request)
        task.resume()
    }

    private let identity: TestIdentity

    func urlSession(_ session: URLSession, didReceive challenge: URLAuthenticationChallenge) async -> (URLSession.AuthChallengeDisposition, URLCredential?) {
        if let trust = challenge.protectionSpace.serverTrust { return (.useCredential, URLCredential(trust: trust)) }
        return (.useCredential, URLCredential(identity: Keys.identity(key: identity.key, certificate: identity.certificate)!, certificates: nil, persistence: .none))
    }

    /// The next message, a text as its bytes. Nil once it is over, or after 5 s.
    func next() -> Data? {
        let got = Mutex<Data?>(nil), done = DispatchSemaphore(value: 0)
        task.receive { result in
            switch result {
            case .success(.data(let data)): got.withLock { $0 = data }
            case .success(.string(let text)): got.withLock { $0 = Data(text.utf8) }
            default: break
            }
            done.signal()
        }
        _ = done.wait(timeout: .now() + 5)
        return got.withLock { $0 }
    }

    /// The id in the next message, when that is `open`, or another one that has an id.
    func nextID(_ type: String = "open") -> String? {
        guard let data = next(), let said = try? JSONDecoder().decode([String: String].self, from: data), said["type"] == type else { return nil }
        return said["id"]
    }

    func send(_ data: Data) { send(.data(data)) }
    func send(text: String) { send(.string(text)) }
    private func send(_ message: URLSessionWebSocketTask.Message) {
        let done = DispatchSemaphore(value: 0)
        task.send(message) { _ in done.signal() }
        _ = done.wait(timeout: .now() + 5)
    }

    var closeCode: Int { task.closeCode.rawValue }
    var closeReason: String { String(decoding: task.closeReason ?? Data(), as: UTF8.self) }
    var status: Int? { (task.response as? HTTPURLResponse)?.statusCode }

    func close() {
        task.cancel(with: .normalClosure, reason: nil)
        session.finishTasksAndInvalidate()
    }
}

/// False when nobody took the connection. Asked instead of writing, which would end the tests with a signal.
func isConnected(_ fd: Int32) -> Bool {
    var address = sockaddr_storage(), size = socklen_t(MemoryLayout<sockaddr_storage>.size)
    return withUnsafeMutablePointer(to: &address) {
        $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { getpeername(fd, $0, &size) == 0 }
    }
}

/// A port nothing listens on just now.
func freePort() -> Int {
    let fd = socket(AF_INET, SOCK_STREAM, 0)
    defer { close(fd) }
    var address = sockaddr_in(), size = socklen_t(MemoryLayout<sockaddr_in>.size)
    address.sin_family = sa_family_t(AF_INET)
    address.sin_addr.s_addr = inet_addr("127.0.0.1")
    return withUnsafeMutablePointer(to: &address) {
        $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
            _ = bind(fd, $0, size)
            getsockname(fd, $0, &size)
        }
        return Int(UInt16(bigEndian: $0.pointee.sin_port))
    }
}

/// Reads until the other end finishes, or 5 s pass in silence.
func readAll(_ fd: Int32) -> Data {
    var patience = timeval(tv_sec: 5, tv_usec: 0)
    setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, &patience, socklen_t(MemoryLayout<timeval>.size))
    var out = Data(), piece = [UInt8](repeating: 0, count: 65536)
    while case let n = read(fd, &piece, piece.count), n > 0 { out.append(contentsOf: piece[..<n]) }
    return out
}

struct Answer {
    var status: Int
    var body: String
}

func send(_ method: String, _ path: String, port: Int, body: Data? = nil, length: Int? = nil) -> Answer? {
    var head = "\(method) \(path) HTTP/1.1\r\nHost: rig\r\nConnection: close\r\nx-mobilerig-from: alpha\r\n"
    if let count = length ?? body?.count { head += "Content-Length: \(count)\r\n" }
    guard let reply = exchange(port: port, as: macIdentity, Data((head + "\r\n").utf8) + (body ?? Data())),
        let end = reply.range(of: "\r\n\r\n"), let status = Int(reply.split(separator: " ")[1])
    else { return nil }
    return Answer(status: status, body: String(reply[end.upperBound...]))
}

// MARK: Devices

final class FakeSession: @unchecked Sendable, DeviceActions {
    let lock = NSLock()
    var frame: (@Sendable (EncodedFrame) -> Void)?
    /// Set while the log is read.
    var log: (@Sendable (LogLine) -> Void)?
    var isLogRead: Bool { lock.withLock { log != nil } }
    var calls: [String] = []
    var closed = false

    func note(_ call: String) { lock.withLock { calls.append(call) } }
    var said: [String] { lock.withLock { calls } }
    private var held: TimeInterval = 0
    /// Makes each rotation slow.
    func hold(_ seconds: TimeInterval) { lock.withLock { held = seconds } }

    func rotate(landscape: Bool) -> ActionResult {
        Thread.sleep(forTimeInterval: lock.withLock { held })
        note("rotate \(landscape)")
        return .done("Rotated.")
    }
    func openURL(_ url: String) -> ActionResult {
        note("url \(url)")
        return .done("Opened.")
    }
    func app(_ action: AppAction, _ package: String) -> ActionResult {
        note("app \(action.rawValue) \(package)")
        return .done("Done.")
    }

    func launch(_ package: String, with words: [String]) -> ActionResult {
        note("launch \(package) \(words)")
        return .done("Done.")
    }

    /// How the daemon asked for the picture to be made.
    var tunings: [(tuning: Tuning, key: Bool)] = []

    var session: DeviceSession {
        DeviceSession(
            start: { frame, _ in self.lock.withLock { self.frame = frame } },
            log: { line in
                self.lock.withLock { self.log = line }
                return { self.lock.withLock { self.log = nil } }
            },
            touch: { self.note("touch \($0) \($1) \($2) \($3)") },
            key: { self.note("key \($0)") },
            actions: self,
            close: { self.lock.withLock { self.closed = true } },
            tune: { tuning, key in self.lock.withLock { self.tunings.append((tuning, key)) } })
    }
}

final class FakeRig: DeviceManager, @unchecked Sendable {
    let lock = NSLock()
    var devices: [Device]
    var ram: [DeviceMemory] = []
    var sessions: [String: FakeSession] = [:]
    var calls: [String] = []
    /// How long opening takes.
    var slow: TimeInterval = 0

    init(_ ids: [String], state: Device.State = .running) {
        devices = ids.map { Device(avd: $0, name: $0, platform: .android, state: state) }
    }

    private func set(_ id: String, _ state: Device.State) {
        for i in devices.indices where devices[i].avd == id { devices[i].state = state }
    }
    func list() -> [Device] { lock.withLock { devices } }
    func memory() -> [DeviceMemory] { lock.withLock { ram } }
    func workloads() -> [Workload] {
        list().filter { $0.state == .running }.map { Workload(id: $0.avd, name: $0.name, kind: .emulator, state: .running, memBytes: 1000) }
    }
    func boot(_ id: String, whole: Bool) -> ActionResult {
        lock.withLock {
            calls.append(whole ? "boot \(id) whole" : "boot \(id)")
            set(id, .running)
        }
        return .done("Booting \(id).")
    }
    func stop(_ id: String) -> ActionResult {
        lock.withLock {
            calls.append("stop \(id)")
            set(id, .off)
        }
        return .done("Stopping \(id).")
    }
    func open(_ id: String) throws -> DeviceSession? {
        Thread.sleep(forTimeInterval: slow)
        return lock.withLock {
            guard devices.contains(where: { $0.avd == id && $0.state == .running }) else { return nil }
            calls.append("open \(id)")
            let session = FakeSession()
            sessions[id] = session
            return session.session
        }
    }
    func install(_ id: String, path: String) -> ActionResult {
        lock.withLock { calls.append("install \(id)") }
        return .done("Installed.")
    }
    func create(_ new: NewDevice, _ making: Making) -> ActionResult {
        lock.withLock { calls.append("create \(new.model) \(new.system) \(new.name)") }
        while lock.withLock({ slow > 0 }), !making.isCanceled { Thread.sleep(forTimeInterval: 0.01) }
        return making.isCanceled ? .fail("Canceled.") : .done("Created.")
    }
    /// Every device but a phone has something to delete.
    func belongings(_ id: String) -> Belongings? {
        list().contains { $0.avd == id && $0.kind != .usb } ? Belongings(bytes: 1000, key: identityKey(id)) : nil
    }
    func delete(_ id: String, key: String) -> ActionResult {
        lock.withLock {
            calls.append("delete \(id)")
            devices.removeAll { $0.avd == id }
        }
        return .done("Deleted.")
    }
    private var reached: Set<Int> = []
    var ports: Set<Int> { lock.withLock { reached } }
    func reach(_ ports: Set<Int>) { lock.withLock { reached = ports } }
    var said: [String] { lock.withLock { calls } }
    func session(_ id: String) -> FakeSession? { lock.withLock { sessions[id] } }
}

// MARK: A viewer

final class Sink: FrameSink, @unchecked Sendable {
    private let lock = NSLock()
    private var texts_: [String] = []
    private var frames_: [Data] = []
    private var closed_: String?
    var waiting = 0

    func send(binary: Data) { lock.withLock { frames_.append(binary) } }
    func send(text: String) { lock.withLock { texts_.append(text) } }
    func close(code: Int, reason: String) { lock.withLock { closed_ = "\(code) \(reason)" } }
    var texts: [String] { lock.withLock { texts_ } }
    /// Each frame's "key" flag and first byte of picture.
    var frames: [[UInt8]] { lock.withLock { frames_.map { [$0[1], $0[10]] } } }
    var closed: String? { lock.withLock { closed_ } }
    func heard(_ piece: String) -> Bool { texts.contains { $0.contains(piece) } }
}

func frame(_ number: UInt8, key: Bool = false) -> EncodedFrame { EncodedFrame(key: key, annexB: Data([number])) }

/// A daemon on loopback with its own folder, stopped when the test ends.
final class TestRig {
    let home = temporaryFolder()
    let rig: FakeRig
    let daemon: Daemon
    let audit: AuditLog
    var port: Int { daemon.ports[0] }

    init(_ rig: FakeRig = FakeRig(["alpha", "bravo"]), change: (inout DaemonOptions, String) -> Void = { _, _ in }) throws {
        self.rig = rig
        audit = AuditLog(path: "\(home)/audit.log")
        var options = DaemonOptions(
            bind: ["127.0.0.1"], port: 0, trust: testTrust(), peerNames: ["alpha"], rig: "rig-alpha", version: "1.0")
        options.devices = .init(manager: rig, uploads: "\(home)/uploads")
        options.audit = audit
        options.hostMemory = { nil }
        change(&options, home)
        daemon = try Daemon(options)
    }

    deinit {
        daemon.stop()
        try? FileManager.default.removeItem(atPath: home)
    }

    /// A viewer watching `avd`.
    func watch(_ avd: String, asksForLogs: Bool = false) -> (Sink, Viewer) {
        let sink = Sink()
        let viewer = daemon.join(sink, by: "alpha", asksForLogs: asksForLogs)
        daemon.receive(Data(#"{"type":"select","avd":"\#(avd)"}"#.utf8), from: viewer)
        eventually { viewer.feed?.avd == avd }
        return (sink, viewer)
    }

    var audited: [String] { audit.recent(50).reversed().map { "\($0.action) \($0.target) \($0.ok)" } }
}
