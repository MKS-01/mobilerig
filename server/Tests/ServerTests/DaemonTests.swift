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

    @Test func `an idle device is warned about, then shut down and audited`() throws {
        let clock = Clock()
        var minutes = 30
        let rig = try TestRig { options, _ in
            options.now = { clock.now }
            options.idleMinutes = { minutes }
        }
        let (sink, _) = rig.watch("alpha")
        _ = rig.rig.stop("bravo")
        rig.daemon.sweep()
        // The time was just cut to less than what has passed: the warning still comes, in full.
        clock.now += 20 * 60
        minutes = 1
        rig.daemon.sweep()
        #expect(sink.heard("shuts down in 2 min"))
        clock.now += 60
        rig.daemon.sweep()
        #expect(!rig.rig.said.contains("stop alpha"))
        clock.now += 61
        rig.daemon.sweep()
        #expect(rig.rig.said.contains("stop alpha"))
        #expect(rig.audited.contains("device.stop alpha (idle) true"))
        // A log removed while the server runs is started again.
        try FileManager.default.removeItem(atPath: "\(rig.home)/audit.log")
        rig.audit.record("device.boot", "alpha", ok: true)
        #expect(rig.audited == ["device.boot alpha true"])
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
        rig.daemon.settle()
        #expect(try String(contentsOfFile: "\(rig.home)/state.json", encoding: .utf8) == #"{"building":false,"linked":["alpha"]}"#)
    }

    @Test func `boot asks past comfortable and refuses at the most, even when confirmed`() throws {
        let fake = FakeRig(["alpha", "bravo", "charlie"], state: .off)
        let rig = try TestRig(fake) { options, _ in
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
        let activity = send("GET", "/v1/activity", port: rig.port)?.body ?? ""
        #expect(activity.contains("everything else") && activity.contains(#""id":"bravo""#))
        // All of iOS is asked for by name, counts as more and is audited as such.
        fake.devices = [Device(avd: "ios-delta", name: "delta", platform: .ios, state: .off, kind: .simulator)]
        fake.ram = [DeviceMemory(avd: "ios-delta", name: "delta", running: false, expectedBytes: 5 * gib, wholeBytes: 30 * gib)]
        #expect(boot("ios-delta", "?whole=1&confirm=1").contains("is full"))
        fake.ram[0].wholeBytes = 10 * gib
        #expect(boot("ios-delta", "?whole=1").contains(#""ok":true"#) && fake.said.last == "boot ios-delta whole")
        #expect(rig.audited.last == "device.boot ios-delta (all of iOS) true")
    }

    @Test func `rig status names Macs by callsign, key and their own name`() throws {
        let rig = try TestRig { options, home in options.namesFile = "\(home)/names.json" }
        let request = "GET /v1/rig HTTP/1.1\r\nHost: rig\r\nConnection: close\r\nx-mobilerig-from: alpha\r\nx-mobilerig-computer: Alpha%07%20Mac\r\n\r\n"
        let reply = exchange(port: rig.port, as: macIdentity, Data(request.utf8)) ?? ""
        #expect(reply.contains(#""computer":"Alpha Mac""#) && reply.contains(#""name":"alpha""#))
        #expect(reply.contains(Keys.fingerprint(pem: macIdentity.certificate)))
    }
}

private final class Clock: @unchecked Sendable {
    var now = Date()
}
