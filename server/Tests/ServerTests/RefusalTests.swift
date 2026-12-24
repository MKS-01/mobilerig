// Who gets in, and what is turned away at the door.
import Foundation
import Network
import Testing

@testable import Server

@Suite(.serialized, .timeLimit(.minutes(2)))
struct RefusalTests {
    private let hello = Data("GET /v1/hello HTTP/1.1\r\nHost: rig\r\nConnection: close\r\n\r\n".utf8)

    @Test func `only a paired Mac on TLS 1_3 gets an answer`() throws {
        let rig = try TestRig()
        #expect(exchange(port: rig.port, as: macIdentity, hello)?.contains("\"rig-alpha\"") == true)
        #expect(exchange(port: rig.port, as: strangerIdentity, hello) == nil)
        #expect(exchange(port: rig.port, as: nil, hello) == nil)
        #expect(exchange(port: rig.port, as: macIdentity, version: .TLSv12, hello) == nil)
        #expect(exchange(port: rig.port, as: nil, tls: false, hello)?.contains("rig-alpha") != true)
        // Idle connections that never show a certificate don't shut the paired Mac out.
        let idle = (0..<70).map { _ in openSocket(rig.port) }
        defer { idle.forEach { close($0) } }
        Thread.sleep(forTimeInterval: 0.5)
        #expect(exchange(port: rig.port, as: macIdentity, hello)?.contains("\"rig-alpha\"") == true)
        // Every address listens with the same pinning.
        let two = try TestRig { options, _ in options.bind = ["127.0.0.1", "::1"] }
        #expect(exchange(host: "::1", port: two.daemon.ports[1], as: macIdentity, hello)?.contains("\"rig-alpha\"") == true)
        #expect(exchange(host: "::1", port: two.daemon.ports[1], as: strangerIdentity, hello) == nil)
    }

    @Test func `nothing starts open, over its number of Macs, or beyond Thunderbolt and loopback`() throws {
        #expect(throws: Trust.Problem.self) { try Trust(key: rigIdentity.key, certificate: rigIdentity.certificate, peers: []) }
        #expect(throws: BindError.self) {
            try TestRig { options, _ in
                options.maxMacs = 1
                options.trust = testTrust(peers: [macIdentity.certificate, strangerIdentity.certificate])
            }
        }
        for address in ["0.0.0.0", "::", "localhost", ""] { #expect(throws: BindError.self) { try checkBind(address) } }
        let made = [("en0", "192.0.2.1"), ("bridge0", "10.0.0.1"), ("lo0", "127.0.0.1")].map { (interface: $0.0, address: $0.1) }
        try checkBind("10.0.0.1", addresses: made)
        try checkBind("127.0.0.1", addresses: made)
        #expect(throws: BindError.self) { try checkBind("192.0.2.1", addresses: made) }
        // One address that is not this Mac's stops the daemon before it listens.
        #expect(throws: BindError.self) { try TestRig { options, _ in options.bind = ["127.0.0.1", "203.0.113.9"] } }
    }

    @Test func `a message that is unknown, padded, out of range or too long is refused`() {
        func refused(_ text: String) -> Bool { (try? ControlMessage.parse(Data(text.utf8))) == nil }
        for text in [
            "nonsense", "[]", #"{"type":"reboot"}"#, #"{"type":"ping","id":1,"x":1}"#, #"{"type":"ping","id":-1}"#,
            #"{"type":"ping","id":true}"#, #"{"type":"touch","id":0,"x":1.1,"y":0,"down":true}"#,
            #"{"type":"touch","id":10,"x":0,"y":0,"down":true}"#, #"{"type":"touch","id":0,"x":0,"y":0,"down":1}"#,
            #"{"type":"key","key":"\n"}"#, #"{"type":"app","action":"format","package":"a.b"}"#,
            #"{"type":"app","action":"stop","package":"a.b;reboot"}"#, #"{"type":"select","avd":"../x"}"#,
            #"{"type":"ping","id":1,"pad":"\#(String(repeating: "x", count: 70_000))"}"#,
        ] {
            #expect(refused(text), "\(text.prefix(60))")
        }
        for url in ["https://x.y/'; reboot; '", "https://x.y/`id`", "https://x.y/a b", "https://x.y/a\\nb", "no-scheme-here",
            "https://x.y/'\u{301}"]
        {
            #expect(!Name.isURL(url), "\(url)")
        }
        #expect(projectName(inRequest: Data(#"{"project":"../etc"}"#.utf8)) == nil)
        #expect(projectName(inRequest: Data(#"{"project":"sample","x":1}"#.utf8)) == nil)
        #expect(try! ControlMessage.parse(Data(#"{"type":"touch","id":0,"x":0,"y":1,"down":true}"#.utf8)) == .touch(id: 0, x: 0, y: 1, down: true))
    }

    @Test func `a viewer's bad or rig-only message ends its session and never reaches the device`() throws {
        let rig = try TestRig()
        for message in [#"{"type":"touch","id":0,"x":2,"y":0,"down":true}"#, #"{"type":"openUrl","url":"x:'"}"#, #"{"type":"log","lines":[]}"#] {
            let (sink, viewer) = rig.watch("alpha")
            rig.daemon.receive(Data(message.utf8), from: viewer)
            #expect(sink.closed?.hasPrefix("1008") == true)
            rig.daemon.leave(viewer)
        }
        let (sink, viewer) = rig.watch("alpha")
        rig.daemon.receive(Data(#"{"type":"ping","id":1}"#.utf8), from: viewer, isText: false)
        #expect(sink.closed?.hasPrefix("1008") == true)
        #expect(rig.rig.session("alpha")?.said == [])
    }

    @Test func `a peer can't pile up work or unsent data`() throws {
        // Never started, so nothing it is given ever leaves.
        let stuck = Connection(NWConnection(host: "127.0.0.1", port: 9, using: .tcp))
        for _ in 0..<17 { stuck.enqueue(Data(count: 1 << 20)) }
        #expect(stuck.isClosed)

        let rig = try TestRig()
        let (sink, viewer) = rig.watch("alpha")
        rig.rig.session("alpha")!.hold(0.3)
        for _ in 0..<10 { rig.daemon.receive(Data(#"{"type":"rotate","to":"portrait"}"#.utf8), from: viewer) }
        #expect(sink.heard("still working"))
        #expect(rig.audited.contains("rotate portrait false"))

        // Choosing a slow device over and over holds up nothing: not others, not this window.
        rig.rig.slow = 8
        let other = rig.daemon.join(Sink(), by: "alpha")
        for _ in 0..<100 { rig.daemon.receive(Data(#"{"type":"select","avd":"bravo"}"#.utf8), from: other) }
        #expect(exchange(port: rig.port, as: macIdentity, hello)?.contains("rig-alpha") == true)
        rig.daemon.receive(Data(#"{"type":"select","avd":null}"#.utf8), from: other)
        rig.daemon.receive(Data(#"{"type":"select","avd":"alpha"}"#.utf8), from: other)
        #expect(eventually(2) { other.feed?.avd == "alpha" })
    }

    @Test func `a build request names a project and nothing else, and is small`() throws {
        let rig = try TestRig { options, home in
            options.builds = BuildQueue(BuildOptions(projects: "\(home)/projects", store: "\(home)/builds", home: home, env: [:], rig: "rig-alpha"))
        }
        #expect(send("POST", "/v1/builds", port: rig.port, body: Data(#"{"project":"../etc"}"#.utf8))?.status == 400)
        #expect(send("POST", "/v1/builds", port: rig.port, body: Data(count: 70_000))?.status == 413)
        #expect(send("POST", "/v1/builds", port: rig.port)?.status == 411)
        #expect(send("GET", "/v1/shell", port: rig.port)?.status == 404)
    }

    @Test func `an upload must be an APK of a stated size, onto a running device`() throws {
        let rig = try TestRig()
        let path = "/v1/devices/alpha/install"
        #expect(send("POST", path, port: rig.port)?.status == 411)
        #expect(send("POST", path, port: rig.port, length: 600 * 1024 * 1024)?.status == 413)
        #expect(send("POST", path, port: rig.port, body: Data("not a zip".utf8))?.status == 415)
        #expect(send("POST", path, port: rig.port, body: Data([0x50, 0x4B, 3, 4, 0]))?.status == 200)
        _ = rig.rig.stop("alpha")
        #expect(send("POST", path, port: rig.port, body: Data([0x50, 0x4B, 3, 4]))?.status == 409)
        #expect(rig.rig.said.filter { $0.hasPrefix("install") } == ["install alpha"])
        #expect((try? FileManager.default.contentsOfDirectory(atPath: "\(rig.home)/uploads")) == [])
    }
}
