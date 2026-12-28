// What viewers see, and what the daemon does on its own: idle shutdown, pause, the memory limit.
import Foundation
import Testing

@testable import Server

private let gib = 1024 * 1024 * 1024

@Suite(.serialized, .timeLimit(.minutes(2)))
struct DaemonTests {
    @Test func `a new viewer starts at a key frame, a lagging one drops frames until the next`() throws {
        let rig = try TestRig()
        let (first, _) = rig.watch("alpha")
        let session = try #require(rig.rig.session("alpha"))
        session.frame?(frame(1, key: true))
        session.frame?(frame(2))
        #expect(eventually { session.isLogRead })
        session.log?(LogLine(t: 1, level: .I, tag: "app", pid: 1, msg: "started"))
        Thread.sleep(forTimeInterval: 0.3)
        // Joining a still screen: the frames since the last key frame, then the log so far.
        let (second, _) = rig.watch("alpha")
        #expect(second.frames == [[1, 1], [0, 2]])
        #expect(first.heard("started") && second.heard("started"))
        #expect(rig.rig.said == ["open alpha"])

        second.waiting = maxUnsentBytes + 1
        session.frame?(frame(3))
        second.waiting = 0
        session.frame?(frame(4))
        session.frame?(frame(5, key: true))
        #expect(second.frames.map { $0[1] } == [1, 2, 5])
        #expect(first.frames.map { $0[1] } == [1, 2, 3, 4, 5])
    }

    @Test func `a log is read only while a Mac asks, and an older app that can't ask still gets it`() throws {
        let rig = try TestRig()
        let (sink, viewer) = rig.watch("alpha", asksForLogs: true)
        let session = try #require(rig.rig.session("alpha"))
        #expect(sink.texts.first?.contains(#""type":"logs""#) == true)
        Thread.sleep(forTimeInterval: 0.2)
        #expect(!session.isLogRead)
        func ask(_ on: Bool) { rig.daemon.receive(Data(#"{"type":"logs","on":\#(on)}"#.utf8), from: viewer) }
        ask(true)
        #expect(eventually { session.isLogRead })
        session.log?(LogLine(t: 1, level: .I, tag: "app", pid: 1, msg: "first"))
        #expect(eventually { sink.heard("first") })

        let (old, other) = rig.watch("alpha")
        #expect(old.heard("first"))
        ask(false)
        Thread.sleep(forTimeInterval: 0.2)
        session.log?(LogLine(t: 2, level: .I, tag: "app", pid: 1, msg: "second"))
        #expect(eventually { old.heard("second") } && !sink.heard("second"))
        // The last one that wants it leaves: the reader ends, and a late line of its goes nowhere.
        let late = session.log
        rig.daemon.leave(other)
        #expect(eventually { !session.isLogRead } && !session.closed)
        late?(LogLine(t: 3, level: .I, tag: "app", pid: 1, msg: "third"))
        ask(true)
        #expect(eventually { session.isLogRead })
        #expect(!sink.heard("third"))
        rig.daemon.leave(viewer)
        #expect(eventually { !session.isLogRead } && session.closed)

        // A simulator's log from before and the new one come from two readers, which can both have a line.
        var said: [String] = []
        let order = LogOrder { said.append($0.msg) }
        func line(_ t: Int) -> LogLine { LogLine(t: t, level: .I, tag: "app", pid: 1, msg: "\(t)") }
        order.now(line(3))
        order.before(line(2))
        order.before(line(3))
        order.now(line(4))
        #expect(said.isEmpty)
        order.start()
        order.now(line(5))
        #expect(said == ["2", "3", "4", "5"])
    }

    @Test func `each viewer has its own device, and one nobody watches is closed`() throws {
        let fake = FakeRig(["alpha", "bravo"])
        fake.slow = 0.2
        let rig = try TestRig(fake)
        let (sink, viewer) = rig.watch("alpha")
        // Asking twice for a device that opens slowly does not close it.
        for _ in 0..<2 { rig.daemon.receive(Data(#"{"type":"select","avd":"bravo"}"#.utf8), from: viewer) }
        #expect(eventually { viewer.feed?.avd == "bravo" })
        #expect(rig.rig.session("alpha")?.closed == true)
        Thread.sleep(forTimeInterval: 0.3)
        #expect(rig.rig.session("bravo")?.closed == false)
        #expect(fake.said == ["open alpha", "open bravo"])

        rig.daemon.receive(Data(#"{"type":"touch","id":0,"x":0.5,"y":0.25,"down":true}"#.utf8), from: viewer)
        rig.daemon.receive(Data(#"{"type":"key","key":"a"}"#.utf8), from: viewer)
        #expect(rig.rig.session("bravo")?.said == ["touch 0 0.5 0.25 true", "key a"])
        rig.daemon.receive(Data(#"{"type":"app","action":"stop","package":"dev.alpha.app"}"#.utf8), from: viewer)
        #expect(eventually { sink.heard("Done.") })
        #expect(eventually { rig.audited.contains("app.stop dev.alpha.app true") })
        rig.daemon.leave(viewer)
        #expect(rig.rig.session("bravo")?.closed == true)
    }

    @Test func `a tunnel carries a device's connection to the Mac and back whole, and ends with its socket`() throws {
        let rig = try TestRig(), port = freePort()
        let tunnel = MacSocket("/v1/tunnel?port=\(port)", port: rig.port)
        #expect(tunnel.next() == Data(#"{"type":"ready"}"#.utf8))
        #expect(eventually { rig.rig.ports == [port] })
        let device = openSocket(port)
        let link = MacSocket("/v1/tunnel/\(try #require(tunnel.nextID()))", port: rig.port)

        let asked = Data((0..<300_000).map { UInt8(truncatingIfNeeded: $0 &* 7) }), answered = Data(asked.reversed())
        Thread.detachNewThread {
            _ = asked.withUnsafeBytes { write(device, $0.baseAddress, $0.count) }
            shutdown(device, SHUT_WR)
        }
        var heard = Data()
        var last = link.next()
        while let piece = last, !piece.isEmpty {
            heard.append(piece)
            last = link.next()
        }
        #expect(heard == asked && last == Data())
        // The device has finished; the answer still gets there.
        for start in stride(from: 0, to: answered.count, by: 65536) { link.send(answered[start..<min(start + 65536, answered.count)]) }
        link.send(Data())
        #expect(readAll(device) == answered)
        close(device)

        // The same Mac again, before the rig noticed that it went: the old socket makes way.
        let again = MacSocket("/v1/tunnel?port=\(port)", port: rig.port)
        #expect(again.next() == Data(#"{"type":"ready"}"#.utf8))
        #expect(tunnel.next() == nil && tunnel.closeCode == 1001)
        let waiting = openSocket(port)
        #expect(again.nextID() != nil)
        again.close()
        #expect(readAll(waiting).isEmpty)
        close(waiting)
        #expect(eventually { rig.audited.sorted() == ["tunnel.close", "tunnel.close", "tunnel.open", "tunnel.open"].map { "\($0) port \(port) true" } })
        #expect(eventually { rig.rig.ports.isEmpty })
        let late = openSocket(port)
        #expect(!isConnected(late))
        close(late)
    }

    @Test func `a paused rig ends what runs, takes nothing new and says who is connected`() throws {
        var paused = false
        let rig = try TestRig { options, home in
            options.paused = { paused }
            options.stateFile = "\(home)/state.json"
        }
        let (sink, _) = rig.watch("alpha")
        paused = true
        rig.daemon.settle()
        #expect(sink.heard("paused") && rig.rig.said.contains("stop alpha") && rig.rig.said.contains("stop bravo"))
        let refused = send("POST", "/v1/devices/alpha/boot", port: rig.port)
        #expect(refused?.status == 409 && refused?.body.contains("is paused") == true)
        #expect(rig.audited.contains("device.boot alpha (refused: paused) false"))
        #expect(send("GET", "/v1/devices", port: rig.port)?.body.contains(#""paused":true"#) == true)
        rig.daemon.settle()
        #expect(try String(contentsOfFile: "\(rig.home)/state.json", encoding: .utf8) == #"{"building":false,"linked":["alpha"]}"#)
    }

    @Test func `memory limits booting: asked past comfortable, refused at the most, and pressure overrides`() throws {
        do {
            let fake = FakeRig(["alpha", "bravo", "charlie"], state: .off)
            let sampler = CountingSampler()
            let rig = try TestRig(fake) { options, _ in
                options.sampler = sampler
                options.hostMemory = {
                    HostMemory(totalBytes: 32 * gib, appBytes: 0, wiredBytes: 0, compressedBytes: 0, cachedBytes: 0, swapUsedBytes: 0, pressure: .normal)
                }
            }
            // 28 GiB for devices: each takes 10, so one is comfortable and two the most.
            fake.ram = fake.devices.map { DeviceMemory(avd: $0.avd, name: $0.name, running: false, expectedBytes: 10 * gib) }
            func boot(_ id: String, _ query: String = "") -> String {
                let answer = send("POST", "/v1/devices/\(id)/boot\(query)", port: rig.port)?.body ?? ""
                fake.ram = fake.ram.map { var m = $0; m.running = fake.list().contains { $0.avd == m.avd && $0.state == .running }; return m }
                return answer
            }
            #expect(boot("alpha").contains(#""ok":true"#))
            #expect(boot("bravo").contains(#""ok":true"#))
            #expect(boot("charlie", "?confirm=1").contains("is full: 2 of 2"))
            #expect(rig.audited.last == "device.boot charlie (refused: full) false")
            // The activity page names only MobileRig's workloads, and one row for everything else.
            let activity = send("GET", "/v1/activity?hardware=0", port: rig.port)?.body ?? ""
            #expect(activity.contains("everything else") && activity.contains(#""id":"bravo""#))
            // The hardware takes a tool to read, so it is left alone when nobody wants it.
            #expect(sampler.asked == 0)
            _ = send("GET", "/v1/activity", port: rig.port)
            #expect(sampler.asked == 1)
            // All of iOS is asked for by name, counts as more and is audited as such.
            fake.devices = [Device(avd: "ios-delta", name: "delta", platform: .ios, state: .off, kind: .simulator)]
            fake.ram = [DeviceMemory(avd: "ios-delta", name: "delta", running: false, expectedBytes: 5 * gib, wholeBytes: 30 * gib)]
            #expect(boot("ios-delta", "?whole=1&confirm=1").contains("is full"))
            fake.ram[0].wholeBytes = 10 * gib
            #expect(boot("ios-delta", "?whole=1").contains(#""ok":true"#) && fake.said.last == "boot ios-delta whole")
            #expect(rig.audited.last == "device.boot ios-delta (all of iOS) true")
        }
        do {
            let phone = footprint(4 * gib)
            let c = capacity(totalBytes: 32 * gib, runningBytes: [], nextBytes: phone, pressure: .normal)
            #expect(c.comfortable == 3 && c.max == 5)
            let tight = capacity(totalBytes: 32 * gib, runningBytes: [phone], nextBytes: phone, pressure: .critical)
            #expect(tight.comfortable == 1 && tight.max == 1 && bootGuard(tight) == .refuse)
            let warm = capacity(totalBytes: 32 * gib, runningBytes: [phone], nextBytes: phone, pressure: .warn)
            #expect(warm.comfortable == 1 && bootGuard(warm) == .warn)
        }
    }
}

private final class Clock: @unchecked Sendable {
    var now = Date()
}

private final class CountingSampler: Sampler, @unchecked Sendable {
    private let lock = NSLock()
    private var count = 0
    var asked: Int { lock.withLock { count } }
    func latest() -> Hardware? {
        lock.withLock { count += 1 }
        return nil
    }
}
