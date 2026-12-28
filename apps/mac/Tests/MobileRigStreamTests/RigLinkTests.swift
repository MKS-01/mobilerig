import Foundation
import Testing

@testable import MobileRigStream

/// The real mobilerigd on loopback, with throwaway identities: both ends of the link as they ship.
@Suite(.serialized, .timeLimit(.minutes(1)))
final class RigLinkTests {
    private let home = FileManager.default.temporaryDirectory.appending(path: "mobilerig-link-\(UUID().uuidString)")
    private var servers: [Process] = []

    init() throws {
        try FileManager.default.createDirectory(
            at: home.appending(path: "peers"), withIntermediateDirectories: true)
        for name in ["rig-alpha", "rig-bravo", "alpha", "bravo"] {
            // The same two steps as RigTrust.identityScript.
            try run("/usr/bin/openssl", "ecparam", "-name", "prime256v1", "-genkey", "-noout", "-out", path("\(name).key"))
            try run("/usr/bin/openssl", "req", "-new", "-x509", "-key", path("\(name).key"), "-out", path("\(name).crt"),
                "-days", "3650", "-subj", "/CN=\(name)")
        }
        // The rig is rig-alpha, and only the Mac "alpha" is paired with it.
        for (from, to) in [("rig-alpha.key", "identity.key"), ("rig-alpha.crt", "identity.crt"), ("alpha.crt", "peers/alpha.crt")] {
            try FileManager.default.copyItem(at: home.appending(path: from), to: home.appending(path: to))
        }
    }

    deinit {
        for server in servers { server.terminate() }
        try? FileManager.default.removeItem(at: home)
    }

    @Test func `only the pinned rig and a paired Mac get through, on TLS 1_3`() async throws {
        do {
            let port = 47412
            let stored = home.appending(path: "builds/1")
            try FileManager.default.createDirectory(at: stored, withIntermediateDirectories: true)
            try Data(#"{"id":1,"project":"sample","status":"passed","queuedAt":1,"artifact":{"name":"app.apk","bytes":2}}"#.utf8)
                .write(to: stored.appending(path: "build.json"))
            try Data("PK".utf8).write(to: stored.appending(path: "app.apk"))
            // `make app-test` builds it first.
            let server = URL(filePath: #filePath).deletingLastPathComponent()
                .appending(path: "../../../../server/.build/debug/mobilerigd").standardizedFileURL.path
            try start(server, "--bind", "127.0.0.1", "--port", "\(port)", "--home", home.path, "--no-devices")

            let paired = try link(as: "alpha", pinning: "rig-alpha", port: port)
            try await untilUp { _ = try await paired.devices() }
            #expect(try await paired.status().peers.map(\.name) == ["alpha"])
            #expect(try await paired.builds().builds.map(\.id) == [1])
            #expect(throws: RigLink.Problem.self) { try RigLink.check(version: 2, of: "rig-alpha") }
            // Loopback is no Thunderbolt Bridge.
            let reach = try await paired.reach()
            // A mobilerigd run from source has no build stamp.
            #expect(!reach.isThunderbolt && reach.server == "0.0.0-dev")
            // An upload goes over the same pinned link, and the rig's refusal comes back in words.
            let apk = home.appending(path: "a.apk")
            try Data(repeating: 1, count: 300_000).write(to: apk)
            #expect(try await paired.install(apk, on: "none") { _ in }.ok == false)
            let fetched = home.appending(path: "b.apk")
            try await paired.download(build: 1, to: fetched)
            #expect(try Data(contentsOf: fetched) == Data("PK".utf8))
            await #expect(throws: URLError.self) { try await paired.download(build: 2, to: home.appending(path: "c.apk")) }
            let socket = paired.streamSocket()
            socket.resume()
            try await socket.send(.string(ControlMessage.ping(id: 7).json))
            // First that the log is off until asked for, which the asking then has to pass the rig's checks.
            try await socket.send(.string(ControlMessage.logs(on: true).json))
            try await socket.send(.string(ControlMessage.ping(id: 8).json))
            for expected in [RigMessage.logs, .pong(id: 7), .pong(id: 8)] {
                guard case .string(let reply) = try await socket.receive() else { return #expect(Bool(false), "expected text") }
                #expect(RigMessage(json: reply) == expected)
            }
            socket.cancel()

            // Another machine answering at the rig's address.
            let wrongRig = try link(as: "alpha", pinning: "rig-bravo", port: port)
            let refusal = await #expect(throws: URLError.self) { try await wrongRig.devices() }
            #expect(refusal?.code == .cancelled)
            await #expect(throws: (any Error).self) { try await self.firstMessage(on: wrongRig) }

            // A Mac the rig was never paired with.
            let stranger = try link(as: "bravo", pinning: "rig-alpha", port: port)
            await #expect(throws: (any Error).self) { try await stranger.devices() }
            await #expect(throws: (any Error).self) { try await stranger.install(apk, on: "none") { _ in } }
            await #expect(throws: (any Error).self) { try await self.firstMessage(on: stranger) }
        }
    }

    @Test func `a device on the rig reaches a dev server on this Mac, until the tunnel ends`() async throws {
        let (port, onRig, dev) = (47414, 47415, 47416)
        let server = URL(filePath: #filePath).deletingLastPathComponent()
            .appending(path: "../../../../server/.build/debug/mobilerigd").standardizedFileURL.path
        try start(server, "--bind", "127.0.0.1", "--port", "\(port)", "--home", home.path, "--no-devices")
        let page = home.appending(path: "bundle.js")
        try Data((0..<3_000_000).map { UInt8(truncatingIfNeeded: $0 &* 7) }).write(to: page)
        try start("/usr/bin/python3", "-m", "http.server", "--bind", "127.0.0.1", "--directory", home.path, "\(dev)")
        let link = try link(as: "alpha", pinning: "rig-alpha", port: port)
        try await untilUp { _ = try await link.reach() }
        try await untilUp { try self.run("/usr/bin/nc", "-z", "127.0.0.1", "\(dev)") }

        let tunnel = Task { await RigTunnel(over: link, port: onRig, localPort: dev).run {} }
        func fetch(to name: String) throws { try run("/usr/bin/curl", "-sf", "-m", "10", "-o", path(name), "http://127.0.0.1:\(onRig)/bundle.js") }
        try await untilUp { try fetch(to: "got.js") }
        #expect(try Data(contentsOf: home.appending(path: "got.js")) == Data(contentsOf: page))
        #expect(await RigTunnel(over: link, port: 5037).run {} == .refused("That port can't be opened."))
        // Nothing runs on this Mac's port: the device hears so at once.
        let nobody = Task { await RigTunnel(over: link, port: 47417, localPort: 47418).run {} }
        try await untilUp { try self.run("/usr/bin/nc", "-z", "127.0.0.1", "47417") }
        #expect(throws: Failed.self) { try run("/usr/bin/curl", "-sf", "-m", "5", "http://127.0.0.1:47417/") }
        nobody.cancel()
        tunnel.cancel()
        #expect(await tunnel.value == .lost)
        try await untilUp { if (try? fetch(to: "late.js")) != nil { throw Failed() } }
    }

    @Test func `the right certificate on TLS 1_2 is refused`() async throws {
        let port = 47413
        try start("/usr/bin/openssl", "s_server", "-accept", "\(port)", "-tls1_2", "-www",
            "-key", path("rig-alpha.key"), "-cert", path("rig-alpha.crt"))
        try await untilUp { try self.run("/usr/bin/nc", "-z", "127.0.0.1", "\(port)") }
        let link = try link(as: "alpha", pinning: "rig-alpha", port: port)
        let refusal = await #expect(throws: URLError.self) { try await link.devices() }
        #expect(refusal?.code == .secureConnectionFailed)
    }

    @Test func `a simulator app is zipped for the rig, and a wrong file never leaves this Mac`() async throws {
        let app = home.appending(path: "Alpha.app")
        try FileManager.default.createDirectory(at: app, withIntermediateDirectories: true)
        func build(for platform: String) throws {
            let info = try PropertyListSerialization.data(
                fromPropertyList: ["CFBundleSupportedPlatforms": [platform]], format: .binary, options: 0)
            try info.write(to: app.appending(path: "Info.plist"))
        }
        try build(for: "iPhoneSimulator")
        let zip = try await AppFile.ready(app, for: .ios, in: home)
        try run("/usr/bin/ditto", "-x", "-k", zip.path, path("out"))
        #expect(try FileManager.default.contentsOfDirectory(atPath: path("out")) == ["Alpha.app"])

        await #expect(throws: AppFile.Problem.notAnApp(.android)) { try await AppFile.ready(app, for: .android, in: self.home) }
        try build(for: "iPhoneOS")
        await #expect(throws: AppFile.Problem.realPhoneOnly) { try await AppFile.ready(app, for: .ios, in: self.home) }
    }

    // MARK: Helpers

    private struct Failed: Error {}

    private func path(_ name: String) -> String { home.appending(path: name).path }

    private func link(as mac: String, pinning rig: String, port: Int) throws -> RigLink {
        func pem(_ name: String) throws -> String { try String(contentsOfFile: path(name), encoding: .utf8) }
        return try RigLink(
            rig: rig, host: "127.0.0.1", port: port, callsign: mac,
            key: pem("\(mac).key"), certificate: pem("\(mac).crt"), pinned: pem("\(rig).crt"))
    }

    private func firstMessage(on link: RigLink) async throws {
        let socket = link.streamSocket()
        socket.resume()
        try await socket.send(.string(ControlMessage.ping(id: 1).json))
        _ = try await socket.receive()
    }

    private func untilUp(_ check: () async throws -> Void) async throws {
        for _ in 0..<50 {
            if (try? await check()) != nil { return }
            try await Task.sleep(for: .milliseconds(100))
        }
        try await check()
    }

    private func start(_ tool: String, _ arguments: String...) throws { servers.append(try launch(tool, arguments)) }

    private func run(_ tool: String, _ arguments: String...) throws {
        let process = try launch(tool, arguments)
        process.waitUntilExit()
        guard process.terminationStatus == 0 else { throw Failed() }
    }

    private func launch(_ tool: String, _ arguments: [String]) throws -> Process {
        let process = Process()
        process.executableURL = URL(filePath: tool)
        process.arguments = arguments
        process.standardInput = FileHandle.nullDevice
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        try process.run()
        return process
    }
}
