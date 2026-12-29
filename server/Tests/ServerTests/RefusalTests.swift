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

    @Test func `Wi-Fi is off until switched on, and a Mac's own server stays on loopback`() throws {
        do {
            let made = [("en0", "fe80::1"), ("en0", "203.0.113.9"), ("en5", "192.168.1.7"), ("en0", "192.168.1.8")].map { (interface: $0.0, address: $0.1) }
            #expect(wirelessAddress(in: made, wifi: ["en0"]) == "192.168.1.8")
            #expect(wirelessAddress(in: made, wifi: []) == nil)

            nonisolated(unsafe) var isOn = false
            let rig = try TestRig { options, _ in
                options.wireless = { isOn }
                options.wirelessAddress = { "127.0.0.1" }
            }
            rig.daemon.followWireless()
            #expect(rig.daemon.wirelessPort == nil)
            isOn = true
            rig.daemon.followWireless()
            let port = try #require(rig.daemon.wirelessPort)
            #expect(exchange(port: port, as: macIdentity, hello)?.contains("\"rig-alpha\"") == true)
            #expect(exchange(port: port, as: strangerIdentity, hello) == nil)
            isOn = false
            rig.daemon.followWireless()
            #expect(rig.daemon.wirelessPort == nil && exchange(port: port, as: macIdentity, hello) == nil)
        }
        do {
            #expect(throws: BindError.self) { try TestRig { options, _ in (options.isLocal, options.bind) = (true, ["127.0.0.1", "10.0.0.1"]) } }
            let rig = try TestRig { options, _ in
                options.isLocal = true
                options.wireless = { true }
                options.wirelessAddress = { "127.0.0.1" }
            }
            rig.daemon.followWireless()
            #expect(rig.daemon.wirelessPort == nil)
            #expect(exchange(port: rig.port, as: strangerIdentity, hello) == nil)
            #expect(exchange(port: rig.port, as: macIdentity, Data("GET /v1/builds HTTP/1.1\r\nHost: x\r\nConnection: close\r\n\r\n".utf8))?.contains("404") == true)
            #expect(Place.onThisMac("No device named alpha on this rig.") == "No device named alpha on this Mac.")
            #expect(Place.onThisMac("No phone program. Press Check again in Settings on the rig.") == "No phone program. Check that Xcode and Android Studio are set up.")
        }
    }

    @Test func `a bad message is refused, and ends the session without reaching the device`() throws {
        do {
            func refused(_ text: String) -> Bool { (try? ControlMessage.parse(Data(text.utf8))) == nil }
            for text in [
                "nonsense", "[]", #"{"type":"reboot"}"#, #"{"type":"ping","id":1,"x":1}"#, #"{"type":"ping","id":-1}"#,
                #"{"type":"ping","id":true}"#, #"{"type":"touch","id":0,"x":1.1,"y":0,"down":true}"#,
                #"{"type":"seen","id":1}"#, #"{"type":"refresh","id":1}"#, #"{"type":"logs","on":1}"#, #"{"type":"logs"}"#, #"{"type":"touch","id":10,"x":0,"y":0,"down":true}"#, #"{"type":"touch","id":0,"x":0,"y":0,"down":1}"#,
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
        do {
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

    @Test func `a tunnel opens only a free port that is not the rig's own, and an id works once`() throws {
        var paused = false
        let rig = try TestRig { options, _ in
            options.paused = { paused }
            options.peerNames = ["alpha", "bravo"]
        }
        func refusal(_ port: String, from name: String = "alpha", on daemon: Int? = nil) -> String {
            let socket = MacSocket("/v1/tunnel?port=\(port)", port: daemon ?? rig.port, from: name)
            defer { socket.close() }
            return socket.next() == nil && socket.closeCode == 1008 ? socket.closeReason : "taken"
        }
        for port in ["", "80", "08081", "70000", "5037", "5554", "7412", "7413", "8554", "\(rig.port)"] {
            #expect(refusal(port) == "That port can't be opened.", "\(port)")
        }
        let port = freePort(), other = freePort()
        #expect(MacSocket("/v1/tunnel?port=\(port)", port: rig.port, as: strangerIdentity).next() == nil)
        #expect(send("GET", "/v1/tunnel?port=\(port)", port: rig.port)?.status == 426)

        let tunnel = MacSocket("/v1/tunnel?port=\(port)", port: rig.port)
        #expect(tunnel.next() != nil)
        #expect(refusal("\(port)", from: "bravo") == "Another Mac is using port \(port) on this rig.")

        let device = openSocket(port)
        defer { close(device) }
        let id = try #require(tunnel.nextID())
        func status(_ id: String) -> Int? {
            let socket = MacSocket("/v1/tunnel/\(id)", port: rig.port)
            defer { socket.close() }
            return socket.next() == nil ? socket.status : nil
        }
        #expect(status(String(repeating: "0", count: 32)) == 404)
        let link = MacSocket("/v1/tunnel/\(id)", port: rig.port)
        link.send(Data("x".utf8))
        #expect(status(id) == 404)

        // More than it holds at once are closed, not queued.
        let crowd = (0..<40).map { _ in openSocket(port) }
        defer { crowd.forEach { close($0) } }
        #expect((0..<31).allSatisfy { _ in tunnel.nextID() != nil })
        #expect(readAll(crowd[39]).isEmpty)

        // Another program has the port. And only so many ports, and only so long to pick a connection up.
        let second = try TestRig()
        second.daemon.tunnels.pickUpSeconds = 0.2
        #expect(refusal("\(port)", on: second.port) == "Port \(port) is in use on this rig.")
        var free: Set<Int> = []
        while free.count < 9 { free.insert(freePort()) }
        let last = free.removeFirst()
        let open = free.map { MacSocket("/v1/tunnel?port=\($0)", port: second.port) }
        #expect(open.allSatisfy { $0.next() != nil })
        #expect(refusal("\(last)", on: second.port) == "Too many ports are open on this rig.")
        let slow = openSocket(free.first!)
        defer { close(slow) }
        let expired = try #require(open[0].nextID())
        #expect(readAll(slow).isEmpty)
        #expect(MacSocket("/v1/tunnel/\(expired)", port: second.port).next() == nil && second.audited.filter { $0.hasSuffix("false") }.count == 2)
        open.forEach { $0.close() }

        paused = true
        #expect(refusal("\(other)").contains("is paused"))
        #expect(rig.audited.contains("tunnel.open port \(other) (refused: paused) false"))
        rig.daemon.settle()
        #expect(tunnel.next() == nil && tunnel.closeReason.contains("is paused"))
        #expect(eventually { rig.audited.contains("tunnel.close port \(port) true") })

        // On the Mac you work on the dev server holds the port, and is left alone.
        let local = try TestRig { options, _ in options.isLocal = true }
        let own = MacSocket("/v1/tunnel?port=\(other)", port: local.port)
        #expect(own.next() == Data(#"{"type":"ready"}"#.utf8))
        let nobody = openSocket(other)
        #expect(!isConnected(nobody))
        close(nobody)
        own.close()
    }

    @Test func `a build reads GitHub only through the Mac that started it, only the owners offered, and never pushes`() throws {
        for (words, isRead) in [
            (["-o", "SendEnv=GIT_PROTOCOL", "git@github.com", "git-upload-pack '/bravo/sdk.git'"], true),
            (["git@github.com", "git-receive-pack 'bravo/sdk.git'"], false), (["git@example.com", "git-upload-pack 'bravo/sdk.git'"], false),
            (["git@github.com", "git-upload-pack 'bravo/sdk'; ls"], false), (["-p", "22", "git@github.com"], false),
        ] { #expect((try? gitRequest(words))?.words == (isRead ? "bravo/sdk" : nil), "\(words)") }

        // Short: a socket's path has 104 bytes at most.
        let path = "/tmp/mobilerig-\(UInt32.random(in: .min ... .max)).sock"
        var paused = false
        let rig = try TestRig { options, home in
            options.paused = { paused }
            options.peerNames = ["alpha", "bravo"]
            write("[project]\nname = \"notes\"\n[android]\ndebug = \"until [ -f go ]; do sleep 0.05; done; exit 1\"\nartifact = \"*.apk\"\n", to: "\(home)/projects/notes/mobilerig.toml")
            var build = BuildOptions(projects: "\(home)/projects", store: "\(home)/builds", home: home, env: ["PATH": "/bin"], rig: "rig-alpha")
            build.git = GitReads(path: path, helper: "x", audit: options.audit)
            options.builds = BuildQueue(build)
        }
        let builds = try #require(rig.daemon.o.builds), go = "\(rig.home)/projects/notes/go"
        /// What git would be told.
        func ask(_ words: String) throws -> (Int32) {
            let fd = try #require(LocalSocket.connect(to: path))
            _ = LocalSocket.write(Data("\(words)\n".utf8), to: fd)
            return fd
        }
        func answer(_ fd: Int32) -> String {
            defer { close(fd) }
            return String(decoding: readAll(fd), as: UTF8.self)
        }
        for query in ["project=../x&owners=bravo", "project=notes&owners=", "project=notes&owners=a%20b", "project=notes"] {
            let socket = MacSocket("/v1/git?\(query)", port: rig.port)
            #expect(socket.next() == nil && socket.closeCode == 1008, "\(query)")
        }
        #expect(MacSocket("/v1/git?project=notes&owners=bravo", port: rig.port, as: strangerIdentity).next() == nil)
        #expect(LocalSocket.connect(to: path) == nil)

        // Another Mac's build gets nothing of this one's.
        let offer = MacSocket("/v1/git?project=notes&owners=bravo", port: rig.port)
        #expect(offer.next() == Data(#"{"type":"ready"}"#.utf8))
        _ = builds.start("notes", by: "bravo")
        #expect(eventually { LocalSocket.connect(to: path).map { close($0) } != nil })
        #expect(answer(try ask("bravo/sdk")).contains("ERR bravo/sdk can't be read: the Mac that started this build does not offer"))
        write("", to: go)
        #expect(eventually { !builds.activity.building })
        try FileManager.default.removeItem(atPath: go)

        _ = builds.start("notes", by: "alpha")
        #expect(eventually { LocalSocket.connect(to: path).map { close($0) } != nil })
        #expect(answer(try ask("charlie/sdk")).contains("ERR charlie/sdk can't be read: the project's files name no repo of charlie."))
        #expect(answer(try ask("bravo/../x")).contains("ERR "))
        let read = try ask("Bravo/sdk")
        let link = MacSocket("/v1/git/\(try #require(offer.nextID("read")))", port: rig.port)
        link.send(Data("refs".utf8))
        link.send(Data())
        #expect(answer(read) == "refs")
        let missing = try ask("bravo/gone")
        let failed = MacSocket("/v1/git/\(try #require(offer.nextID("read")))", port: rig.port)
        failed.send(text: #"{"type":"failed","why":"repo"}"#)
        #expect(answer(missing).contains("ERR bravo/gone can't be read by the GitHub account"))
        let odd = try ask("bravo/odd")
        let rude = MacSocket("/v1/git/\(try #require(offer.nextID("read")))", port: rig.port)
        rude.send(text: #"{"type":"failed","why":"words of its own"}"#)
        #expect(rude.next() == nil && rude.closeCode == 1008 && answer(odd).isEmpty)
        write("", to: go)
        // The build's error names the repo, and the offer ends with the build.
        #expect(eventually { builds.list().builds.first?.error?.hasPrefix("The build exited with 1. bravo/gone can't be read") == true })
        #expect(offer.next() == nil && offer.closeCode == 1000)
        #expect(eventually { LocalSocket.connect(to: path) == nil })
        #expect(rig.audited.contains("git.read notes: sdk true") && rig.audited.contains("git.read notes: sdk false"))

        paused = true
        let late = MacSocket("/v1/git?project=notes&owners=bravo", port: rig.port)
        #expect(late.next() == nil && late.closeReason.contains("is paused"))
    }

    @Test func `a build request or an upload is taken only in its stated shape`() throws {
        do {
            var paused = false
            let rig = try TestRig { options, home in
                options.paused = { paused }
                options.builds = BuildQueue(BuildOptions(projects: "\(home)/projects", store: "\(home)/builds", home: home, env: [:], rig: "rig-alpha"))
            }
            #expect(send("POST", "/v1/builds", port: rig.port, body: Data(#"{"project":"../etc"}"#.utf8))?.status == 400)
            #expect(send("POST", "/v1/builds", port: rig.port, body: Data(#"{"project":"alpha","platform":"web"}"#.utf8))?.status == 400)
            #expect(send("POST", "/v1/builds", port: rig.port, body: Data(count: 70_000))?.status == 413)
            #expect(send("POST", "/v1/builds", port: rig.port)?.status == 411)
            #expect(send("POST", "/v1/projects/remove", port: rig.port, body: Data(#"{"project":"../etc"}"#.utf8))?.status == 400)
            paused = true
            #expect(send("POST", "/v1/projects/remove", port: rig.port, body: Data(#"{"project":"alpha"}"#.utf8))?.body.contains("is paused") == true)
            #expect(send("GET", "/v1/shell", port: rig.port)?.status == 404)
        }
        do {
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

    @Test func `a device is added or deleted only as asked, never while paused, and each try is audited`() throws {
        let fake = FakeRig(["alpha", "bravo"])
        fake.devices.append(Device(avd: "usb-0000000a", name: "charlie", platform: .android, state: .running, kind: .usb))
        var paused = false
        let rig = try TestRig(fake) { options, _ in options.paused = { paused } }
        func post(_ path: String, _ body: String) -> Answer? { send("POST", path, port: rig.port, body: Data(body.utf8)) }
        func order(_ name: String, _ more: String = "") -> String { #"{"model":"pixel_9","system":"android-36","name":"\#(name)"\#(more)}"# }

        for bad in [order("-delta"), order("a=b"), order(#"a\nhw.x=1"#), order(""), order("delta", #","path":"/x""#), "[]"] {
            #expect(post("/v1/devices", bad)?.status == 400, "\(bad)")
        }
        #expect(send("POST", "/v1/devices", port: rig.port)?.status == 411)
        #expect(send("POST", "/v1/devices", port: rig.port, body: Data(count: 70_000))?.status == 413)
        // A delete names the device the person was asked about, and a phone is not one.
        #expect(post("/v1/devices/alpha/delete", "{}")?.status == 400)
        #expect(post("/v1/devices/alpha/delete", #"{"key":"\#(identityKey("bravo"))"}"#)?.status == 409)
        #expect(send("GET", "/v1/devices/usb-0000000a/belongings", port: rig.port)?.status == 404)
        #expect(post("/v1/devices/usb-0000000a/delete", #"{"key":"\#(identityKey("usb-0000000a"))"}"#)?.status == 409)
        paused = true
        #expect(post("/v1/devices", order("delta"))?.status == 409)
        #expect(post("/v1/devices/alpha/delete", #"{"key":"\#(identityKey("alpha"))"}"#)?.status == 409)
        #expect(fake.said.isEmpty)
        #expect(rig.audited.suffix(2) == ["device.create pixel_9 with android-36 (refused: paused) false", "device.delete alpha (refused: paused) false"])

        // At the rig itself, one under way ends as soon as the rig is paused.
        fake.slow = 1
        let log = AuditLog(path: "\(rig.home)/window.log"), since = Date()
        let atRig = DeviceCommand(manager: fake, audit: log) { Date().timeIntervalSince(since) > 0.3 }
        #expect(atRig.run(["add", "pixel_9", "android-36", "delta"]) { _ in } == 1)
        fake.slow = 0
        #expect(try String(contentsOfFile: "\(rig.home)/window.log", encoding: .utf8).contains(#""ok":false"#))

        paused = false
        let (sink, _) = rig.watch("alpha")
        #expect(post("/v1/devices/alpha/delete", #"{"key":"\#(identityKey("alpha"))"}"#)?.status == 200)
        #expect(sink.texts.last?.contains(#""avd":null"#) == true && !fake.list().contains { $0.avd == "alpha" })
        // One that takes long shows in the list, can be canceled, and only so many may wait.
        fake.slow = 1
        #expect((0..<9).map { post("/v1/devices", order("delta \($0)"))?.status } == Array(repeating: 200, count: 8) + [409])
        #expect(send("GET", "/v1/devices", port: rig.port)?.body.contains(#""name":"delta 7""#) == true)
        #expect(send("POST", "/v1/adding/1/cancel", port: rig.port)?.status == 200)
        #expect(eventually { fake.said.contains("create pixel_9 android-36 delta 1") })
        paused = true
        rig.daemon.settle()
        #expect(send("GET", "/v1/devices", port: rig.port)?.body.contains("delta") == false)
    }
}
