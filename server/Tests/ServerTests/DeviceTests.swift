// What goes to adb, a phone and simctl, and what is read back from them.
import CryptoKit
import Foundation
import Testing

@testable import Server

private let gib = 1024 * 1024 * 1024

@Suite(.serialized, .timeLimit(.minutes(2)))
struct DeviceTests {
    @Test func `device commands are quoted, and a value that could escape them is refused`() {
        #expect(Adb.appArguments(.stop, "dev.mobilerig.movieshelf") == ["shell", "am force-stop 'dev.mobilerig.movieshelf'"])
        #expect(Adb.urlArguments("movieshelf://film/1?a=b&c=d")?.last == "am start -a android.intent.action.VIEW -d 'movieshelf://film/1?a=b&c=d'")
        #expect(Adb.appArguments(.stop, "a.b;reboot") == nil)
        #expect(Adb.urlArguments("x://'; reboot") == nil)
        #expect(Adb.navigationArguments("GoBack") != nil && Adb.navigationArguments("a") == nil)
        #expect(emulatorArguments("-wipe-data", EmulatorPorts(console: 5554, grpc: 8554)) == nil)
        #expect(emulatorArguments("alpha", EmulatorPorts(console: 5554, grpc: 8554))?.contains("-grpc-use-token") == true)
        #expect(freePorts([5554]) == EmulatorPorts(console: 5556, grpc: 8556))
        let udid = "00000000-0000-0000-0000-000000000000"
        #expect(simulatorAppArguments(.stop, udid, "dev.my-app.App") == ["terminate", udid, "dev.my-app.App"])
        #expect(simulatorAppArguments(.stop, udid, "--all") == nil)
        #expect(simulatorURLArguments(udid, "FILE:///etc/hosts") == nil)
    }

    @Test func `an emulator's AVD, discovery file and log lines are read`() throws {
        let home = temporaryFolder()
        write(
            "avd.ini.displayname=Fold_One\nimage.sysdir.1=system-images/android-36/x/\nabi.type=arm64-v8a\nhw.ramSize=2G\nhw.sensor.hinge=yes\nhw.sensor.posture_list=1, 2, 3\n",
            to: "\(home)/.android/avd/alpha.avd/config.ini")
        write("", to: "\(home)/.android/avd/bad name.avd/config.ini")
        let avd = try #require(listAvds(home).first)
        #expect(listAvds(home).count == 1 && avd.name == "Fold One" && avd.api == 36)
        #expect(avd.postures == [.closed, .half, .open])
        #expect(parseRamSize("hw.ramSize = 2048M") == 2 * gib)
        #expect(withKeyboard("hw.keyboard = no\nhw.keyboard.lid=yes\n") == "hw.keyboard.lid=yes\nhw.keyboard=yes\n")
        #expect(withKeyboard("hw.keyboard=yes\n") == nil)
        #expect(parseDiscovery("avd.name=alpha\ngrpc.port=8554\ngrpc.token=t\nport.serial=5554\n")?.consolePort == 5554)
        #expect(parseDiscovery("avd.name=alpha\n") == nil)
        // Android Studio gives an AVD a name with spaces; everything else here goes by its id.
        #expect(parseDiscovery("avd.name=Alpha One\navd.id=Alpha_One\ngrpc.port=8554\ngrpc.token=t\n")?.avd == "Alpha_One")
        let line = try #require(parseLogcat("  1734412345.123  1234  1256 I Tag     : \(String(repeating: "m", count: 2000))"))
        #expect(line.t == 1_734_412_345_123 && line.tag == "Tag" && line.msg.count == Limits.logMessageChars)
        #expect(parseLogcat("--------- beginning of main") == nil)
    }

    @Test func `touches land on the folded screen, and pictures carry their shape`() throws {
        let fold = FoldRegion(width: 1080, height: 2400, x: 100, y: 0)
        let folded = touchPoint(x: 1, y: 1, frame: FrameShape(width: 720, height: 1600, fold: fold), panelWidth: 2200, panelHeight: 2400)
        #expect(folded == (1179, 2399))
        let turned = touchPoint(x: 1, y: 0, frame: FrameShape(width: 1600, height: 720), panelWidth: 1080, panelHeight: 2400)
        #expect(turned == (2399, 0))
        // Image { format = 1 { width = 3, height = 4 }, image = 4 }
        let message = Proto.make {
            $0.message(1) {
                $0.int(3, 2)
                $0.int(4, 1)
            }
            $0.bytes(4, Data([1, 2, 3, 4, 5, 6]))
        }
        let picture = try #require(Picture([UInt8](message)))
        #expect(picture.width == 2 && picture.height == 1 && Array(picture.message[picture.pixels]) == [1, 2, 3, 4, 5, 6])
        #expect(Picture([UInt8](message.dropLast())) == nil)
    }

    @Test func `an emulator that ignores its shutdown is killed, so its memory comes back`() throws {
        let home = temporaryFolder()
        write("#!/bin/sh\nexit 0\n", to: "\(home)/sdk/platform-tools/adb", executable: true)
        write("", to: "\(home)/.android/avd/alpha.avd/config.ini")
        // Remembered for this very AVD, by what its folder is and not by its name.
        var folder = stat()
        #expect(lstat("\(home)/.android/avd/alpha.avd", &folder) == 0)
        let key = identityKey("alpha \(folder.st_ino) \(folder.st_birthtimespec.tv_sec)")
        write(#"{"\#(key)":\#(3 * gib),"alpha":\#(9 * gib)}"#, to: "\(home)/emulators.json")
        let stubborn = try Child(["/bin/sleep", "60"])
        write(
            "avd.name=alpha\ngrpc.port=1\ngrpc.token=t\n",
            to: "\(home)/Library/Caches/TemporaryItems/avd/running/pid_\(stubborn.pid).ini")
        let android = AndroidDevices(home: home, sdk: "\(home)/sdk", box: 1600, notes: "\(home)/emulators.json", stopTimeout: 0.2)
        #expect(android.list().first?.state == .running)
        // Just started, so it counts as what it last took and not as the little it holds yet.
        let memory = try #require(android.memory().first)
        #expect(memory.running && memory.usedBytes == nil && memory.expectedBytes == 3 * gib)
        // Read by a tool of Apple's, whose words may change: a real process and not a sample.
        #expect(try #require(processStats([stubborn.pid])[stubborn.pid]?.memBytes) > 0)
        #expect(android.stop("alpha").ok)
        #expect(stubborn.wait(15) != nil)
    }

    @Test func `an emulator that is still booting can be stopped, before it says it is there`() throws {
        let home = temporaryFolder()
        write("#!/bin/sh\nexit 0\n", to: "\(home)/sdk/platform-tools/adb", executable: true)
        write("#!/bin/sh\nexec sleep 60\n", to: "\(home)/sdk/emulator/emulator", executable: true)
        write("avd.ini.displayname=Alpha One\n", to: "\(home)/.android/avd/Alpha_One.avd/config.ini")
        let android = AndroidDevices(home: home, sdk: "\(home)/sdk", box: 1600, notes: "\(home)/emulators.json")
        #expect(android.boot("Alpha_One", whole: false).text == "Booting Alpha One.")
        #expect(android.list().first?.state == .booting)
        #expect(android.stop("Alpha_One").ok)
        #expect(eventually { android.list().first?.state == .off })
    }

    @Test func `an Android version comes only under accepted terms and undamaged, and goes with its last device`() throws {
        let home = temporaryFolder(), sdk = "\(home)/sdk", images = "\(home)/android-images"
        write("", to: "\(sdk)/system-images/android-36/google_apis_playstore/arm64-v8a/system.img")
        write("Pkg.Revision=37.3.10", to: "\(sdk)/emulator/source.properties")
        // As Google's own tool: it lists models, and makes an AVD from an image of the SDK.
        write(
            """
            #!/bin/sh
            if [ "$1" = list ]; then printf 'id: 3 or "wearos_square"\\n    Name: Wear\\n---\\nid: 4 or "pixel_9"\\n    Name: Pixel 9\\n'; exit; fi
            mkdir -p "$ANDROID_AVD_HOME/$4.avd" && : > "$ANDROID_AVD_HOME/$4.ini"
            printf 'hw.ramSize=2G\\nhw.lcd.width=1280\\nhw.lcd.height=2856\\nimage.sysdir.1=system-images/android-36/x/\\n' > "$ANDROID_AVD_HOME/$4.avd/config.ini"

            """, to: "\(sdk)/cmdline-tools/latest/bin/avdmanager", executable: true)
        write("", to: "\(home)/zip/arm64-v8a/system.img")
        #expect(Child.run(["/usr/bin/bsdtar", "-a", "-cf", "\(home)/image.zip", "-C", "\(home)/zip", "arm64-v8a"]).ok)
        let zip = try Data(contentsOf: URL(filePath: "\(home)/image.zip"))
        let hex = { (data: Data) in Insecure.SHA1.hash(data: data).map { String(format: "%02x", $0) }.joined() }
        func package(_ id: String, _ emulator: Int, channel: Int = 0) -> String {
            """
            <remotePackage path="system-images;\(id);google_apis_playstore;arm64-v8a"><uses-license ref="terms"/>
            <dependencies><dependency path="emulator"><min-revision><major>\(emulator)</major></min-revision></dependency></dependencies>
            <channelRef ref="channel-\(channel)"/><archives><archive><complete><size>\(zip.count)</size>
            <checksum type="sha1">\(hex(zip))</checksum><url>image.zip</url></complete></archive></archives></remotePackage>
            """
        }
        // Too new for this emulator, a beta, and a second name for what is here: none is offered.
        let list = "<sdk><license id=\"terms\">Be  good.</license>" + package("android-37.0", 37) + package("android-37.1", 99)
            + package("android-38", 37, channel: 1) + package("android-36.1", 37) + "</sdk>"
        let damaged = Held<Bool>()
        damaged.set(true)
        let android = AndroidDevices(
            home: home, sdk: sdk, box: 1600, notes: nil, java: "", bootTimeout: 1, stopTimeout: 1,
            fetch: { url, file, _, _ in
                let isList = url.hasSuffix(".xml")
                try? (isList ? Data(list.utf8) : damaged.end() == true ? Data("half".utf8) : zip).write(to: URL(filePath: file))
                return nil
            })
        let offer = android.catalog()
        #expect(offer.models.map(\.id) == ["pixel_9"])
        #expect(offer.systems.map(\.id) == ["android-37.0", "android-36"] && offer.systems.map { $0.downloadBytes != nil } == [true, false])

        func add(_ name: String) -> ActionResult { android.create(NewDevice(model: "pixel_9", system: "android-37.0", name: name)!, Making()) }
        #expect(add("delta").text.contains("terms"))
        write(hex(Data("Be good.".utf8)), to: "\(sdk)/licenses/terms")
        #expect(add("delta").text.contains("damaged"))
        #expect((try? FileManager.default.contentsOfDirectory(atPath: images)) == [] && android.list().isEmpty)
        #expect(add("delta").ok && add("echo two").ok && !add("Delta").ok)
        #expect(android.list().map(\.avd) == ["delta", "echo_two"] && android.list().map(\.api) == [37, 37])
        // The emulator takes 4 GB for a screen this large whatever it is told, so it is counted as that.
        #expect(android.memory().first?.configuredBytes == 4 * gib)

        let first = try #require(android.belongings("delta")), second = try #require(android.belongings("echo_two"))
        #expect(first.system == nil && !android.delete("echo_two", key: first.key).ok)
        #expect(android.delete("delta", key: first.key).ok && FileManager.default.fileExists(atPath: "\(images)/android-37.0"))
        // One whose config can't be read might run it too, so the image stays.
        write("", to: "\(home)/.android/avd/foxtrot.avd/config.ini")
        #expect(android.belongings("echo_two")?.system == nil)
        try FileManager.default.removeItem(atPath: "\(home)/.android/avd/foxtrot.avd")
        // Started by the other mobilerigd a moment ago: not to be pulled from under it.
        let starting = try Child(["/bin/sh", "-c", "sleep 30; :", "emulator", "-avd", "echo_two", "-no-window"])
        #expect(android.delete("echo_two", key: second.key).text.contains("booting"))
        starting.signal(SIGKILL)
        _ = starting.wait(5)
        write("half", to: "\(images)/.new-android-35/image.zip")
        write("half", to: "\(home)/.android/avd/.deleted-1/data.img")
        android.tidy()
        #expect(android.belongings("echo_two")?.system == "Android 17" && android.delete("echo_two", key: second.key).ok)
        #expect((try? FileManager.default.contentsOfDirectory(atPath: images)) == [])
        #expect((try? FileManager.default.contentsOfDirectory(atPath: "\(home)/.android/avd")) == [])
    }

    @Test func `phones are listed only on a cable, by a hash, and driven with our messages`() {
        let phones = parseUsbPhones("""
            List of devices attached
            R5CT00000 device usb:1-1 product:x model:Pixel_9 device:y
            emulator-5554 device product:x model:sdk
            192.0.2.7:5555 device product:x model:y
            """)
        #expect(phones.map(\.model) == ["Pixel-9"])
        #expect(usbID("R5CT00000").hasPrefix("usb-") && !usbID("R5CT00000").contains("R5CT"))
        #expect([UInt8](PhoneMessage.touch(.move, finger: 1, x: 0.5, y: 2)) == [1, 1, 1, 128, 0, 255, 255])
        #expect([UInt8](PhoneMessage.key(down: true, 187)) == [2, 1, 0, 187])
        #expect([UInt8](PhoneMessage.text("a")) == [3, 0, 1, 97])
        // The name the program on the phone accepts.
        #expect(PhoneMessage.newName().wholeMatch(of: #/mobilerig_[0-9a-f]{16}/#) != nil)
    }

    @Test func `simulators are listed under readable ids, iPhones first, and typed into`() throws {
        let udid = "0000000A-0000-0000-0000-000000000000"
        let json = """
            {"devices":{"x.iOS-27-0":[{"udid":"\(udid)","isAvailable":true,"name":"iPad mini","state":"Shutdown"},
            {"udid":"\(udid)","isAvailable":true,"name":"iPhone 17e","state":"Booted"},{"udid":"bad","isAvailable":true,"name":"x"}],
            "x.iOS-27-1":[{"udid":"\(udid)","isAvailable":true,"name":"iPhone Duo","state":"Shutdown","deviceTypeIdentifier":"x.iPhone-Duo"}],
            "x.watchOS-12-0":[{"udid":"\(udid)","isAvailable":true,"name":"Watch"}]}}
            """
        let found = try #require(parseSimulators(Data(json.utf8)))
        #expect(Set(found.map(\.id)) == ["ios-iphone-17e-27.0", "ios-iphone-duo-27.1", "ios-ipad-mini-27.0"] && found.last?.isTablet == true)
        #expect(found.filter(\.folds).map(\.name) == ["iPhone Duo"] && found.filter { $0.state == .running }.map(\.name) == ["iPhone 17e"])
        // What can be made: iPhones and iPads for an iOS that is installed, twins that differ in memory last.
        let types = ["iPad Pro (M5) (16GB)", "iPad Pro (M5)", "Apple TV"].enumerated().map {
            #"{"identifier":"type.\#($0)","name":"\#($1)","productFamily":"\#($1.prefix(4) == "iPad" ? "iPad" : "Apple TV")"}"#
        }.joined(separator: ",")
        let kinds = #"{"runtimes":[{"identifier":"x.iOS-27-0","version":"27.0","platform":"iOS","isAvailable":true,"supportedDeviceTypes":[\#(types)]},{"identifier":"x.iOS-26-0","version":"26.0","platform":"iOS","isAvailable":false}]}"#
        let catalog = try #require(parseSimulatorCatalog(Data(kinds.utf8)))
        #expect(catalog.systems.map(\.name) == ["iOS 27.0"] && catalog.models.map(\.id) == ["type.1", "type.0"])
        var input = SimulatorInput()
        #expect(input.touch(id: 0, x: 0.5, y: 0.25, pressed: true) == "t d 0.50000 0.25000")
        #expect(input.touch(id: 0, x: 0.5, y: 0.5, pressed: true) == "t m 0.50000 0.50000")
        #expect(input.touch(id: 0, x: 0.5, y: 0.5, pressed: false) == "t u 0.50000 0.50000")
        #expect(input.touch(id: 1, x: 0, y: 0, pressed: true) == nil)
        #expect(["H", "?", "Enter", "GoHome", "é"].map(SimulatorInput.key) == ["k 11 1", "k 56 1", "k 40 0", "h", nil])
        let log = #"{"timestamp":"1970-01-01 05:30:01.250000+0530","messageType":"Error","eventMessage":"boom","processImagePath":"/a/App","processID":7}"#
        let line = try #require(parseSimulatorLog(log))
        #expect(line.t == 1250 && line.level == .E && line.tag == "App" && line.pid == 7)
        #expect(parseSimulatorLog("Filtering the log data using …") == nil)
    }

    @Test func `a simulator build is accepted, the rest refused, leaving nothing behind`() throws {
        let home = temporaryFolder()
        func zip(_ name: String, platform: String, link: String? = nil) -> String {
            let app = "\(home)/\(name)/Alpha.app"
            write(
                "<?xml version=\"1.0\"?><plist version=\"1.0\"><dict><key>CFBundleSupportedPlatforms</key><array><string>\(platform)</string></array></dict></plist>",
                to: "\(app)/Info.plist")
            if let link { try! FileManager.default.createSymbolicLink(atPath: "\(app)/out", withDestinationPath: link) }
            let path = "\(home)/\(name).zip"
            _ = Child.run(["/usr/bin/zip", "-qry", path, "Alpha.app"], cwd: "\(home)/\(name)")
            return path
        }
        func refusal(_ path: String, _ limits: AppLimits = AppLimits()) -> String? {
            guard case .refused(let why) = unpackApp(path, limits: limits) else { return nil }
            return why
        }
        guard case .app(_, let folder) = unpackApp(zip("good", platform: "iPhoneSimulator")) else { return #expect(Bool(false)) }
        try FileManager.default.removeItem(atPath: folder)
        #expect(refusal(zip("real", platform: "iPhoneOS"))?.contains("real iPhone") == true)
        #expect(refusal(zip("leak", platform: "iPhoneSimulator", link: "/etc/hosts"))?.contains("outside itself") == true)
        #expect(refusal("\(home)/good.zip", AppLimits(bytes: 10, entries: 50_000))?.contains("more than") == true)
        write("junk", to: "\(home)/junk.zip")
        #expect(refusal("\(home)/junk.zip") != nil)
        #expect(try FileManager.default.contentsOfDirectory(atPath: home).filter { $0.hasPrefix("app-") } == [])
    }

    @Test func `a simulator can be stopped while booting, and a slow simctl holds nobody up`() throws {
        let home = temporaryFolder()
        let list = #"{"devices":{"x.iOS-27-0":[{"udid":"0000000A-0000-0000-0000-000000000000","isAvailable":true,"name":"iPhone","state":"Shutdown"}]}}"#
        write(
            "#!/bin/sh\necho \"$1\" >> \(home)/calls\ncase $1 in list) echo '\(list)';; bootstatus) sleep 2;; esac\n",
            to: "\(home)/xcode/usr/bin/simctl", executable: true)
        let simulators = SimulatorDevices(developerDir: "\(home)/xcode", mirror: "/usr/bin/true", box: 1600)
        #expect(simulators.boot("ios-iphone-27.0", whole: false).ok)
        #expect(simulators.stop("ios-iphone-27.0").ok)
        #expect(eventually { (try? String(contentsOfFile: "\(home)/calls", encoding: .utf8))?.contains("shutdown") == true })

        let reads = Counter()
        let slow = Shared<Int>(age: 0, patience: 0.05) {
            let n = reads.next()
            if n > 1 { Thread.sleep(forTimeInterval: 1) }
            return n
        }
        #expect(slow.get() == 1)
        let started = Date()
        #expect(slow.get() == 1 && Date().timeIntervalSince(started) < 0.5)
    }

    @Test func `a simulator boots light, all of iOS only when asked, and what it took is remembered`() throws {
        // Health never stops looking for it.
        #expect(!unneededServices.contains("sleepd"))
        let home = temporaryFolder()
        let services = "\(home)/ios/System/Library/LaunchDaemons"
        write("", to: "\(services)/com.apple.chronod.plist")
        write("", to: "\(services)/com.apple.apsd.plist")
        write("Shutdown", to: "\(home)/state")
        let id = "ios-iphone-27.0", udid = "0000000A-0000-0000-0000-000000000000"
        // A boot waits for as long as `hold` is there.
        write(
            """
            #!/bin/sh
            echo "$*" >> \(home)/calls
            case $1 in
            list) echo '{"devices":{"x.iOS-27-0":[{"udid":"\(udid)","isAvailable":true,"name":"iPhone","state":"'$(cat \(home)/state)'"}]}}';;
            boot) echo Booted > \(home)/state;;
            shutdown) echo Shutdown > \(home)/state;;
            bootstatus) while [ -e \(home)/hold ]; do sleep 0.1; done;;
            getenv) echo \(home)/ios;;
            esac
            """, to: "\(home)/xcode/usr/bin/simctl", executable: true)
        func stops() -> [Substring] {
            ((try? String(contentsOfFile: "\(home)/calls", encoding: .utf8)) ?? "").split(separator: "\n").filter { $0.contains("bootout") }
        }
        let file = "\(home)/simulators.json"
        let rig = SimulatorDevices(developerDir: "\(home)/xcode", mirror: "/usr/bin/true", box: 1600, notes: file)
        func becomes(_ state: Device.State) -> Bool { eventually { rig.list().first?.state == state } }

        // Stopped while it boots, then booted whole: the first boot ends late and leaves the second alone.
        write("", to: "\(home)/hold")
        #expect(rig.boot(id, whole: false).ok && rig.stop(id).ok && becomes(.off))
        #expect(rig.boot(id, whole: true).ok)
        try FileManager.default.removeItem(atPath: "\(home)/hold")
        #expect(becomes(.running))
        Thread.sleep(forTimeInterval: 0.5)
        #expect(stops() == [] && SimulatorNotes(path: file)[udid].kind == .whole)

        #expect(rig.stop(id).ok && becomes(.off) && rig.boot(id, whole: false).ok && becomes(.running))
        // Only what is on the list, and push is not.
        #expect(stops() == ["spawn \(udid) launchctl bootout user/foreground \(services)/com.apple.chronod.plist"])
        #expect(SimulatorNotes(path: file)[udid].kind == .light)

        let notes = SimulatorNotes(path: file)
        notes.measured(udid, 5 * gib)
        notes.measured(udid, gib)
        #expect(SimulatorNotes(path: file)[udid].expected == 5 * gib)
        // One nobody noted the boot of may have all of iOS: counted so, and never remembered as light.
        notes.measured("bravo", 10 * gib)
        #expect(notes["bravo"].expected == wholeBytes && notes["bravo"].light == nil)
    }

    @Test func `managers share one list and are routed by prefix`() {
        let base = FakeRig(["alpha"]), phones = FakeRig(["usb-1"])
        let all = CombinedDevices(base, [("usb-", phones)])
        #expect(all.list().map(\.avd) == ["alpha", "usb-1"])
        #expect(all.stop("usb-1").ok && phones.said == ["stop usb-1"] && base.said == [])
    }

    @Test func `the design's sum holds, and the kernel's pressure overrides it`() {
        let phone = footprint(4 * gib)
        let c = capacity(totalBytes: 32 * gib, runningBytes: [], nextBytes: phone, pressure: .normal)
        #expect(c.comfortable == 3 && c.max == 5)
        let tight = capacity(totalBytes: 32 * gib, runningBytes: [phone], nextBytes: phone, pressure: .critical)
        #expect(tight.comfortable == 1 && tight.max == 1 && bootGuard(tight) == .refuse)
        let warm = capacity(totalBytes: 32 * gib, runningBytes: [phone], nextBytes: phone, pressure: .warn)
        #expect(warm.comfortable == 1 && bootGuard(warm) == .warn)
    }

    @Test func `what a running tool prints arrives while it runs, and is freed as it goes`() throws {
        let child = try Child(["/bin/sh", "-c", "echo one; exec sleep 30"], output: .pipe)
        defer { child.signalGroup(SIGKILL) }
        let lock = NSLock()
        var got = Data()
        weak var temporary: NSObject?
        child.stream { piece in
            let object = NSObject()
            _ = Unmanaged.passRetained(object).autorelease()
            lock.withLock { (got, temporary) = (got + piece, object) }
        }
        #expect(eventually { lock.withLock { got == Data("one\n".utf8) } })
        // The thread is still reading, so only a pool of its own can have freed it.
        #expect(eventually { lock.withLock { temporary == nil } })
    }

    @Test func `this Mac's memory and a macmon line are read`() throws {
        let memory = try #require(readHostMemory())
        #expect(memory.totalBytes == totalMemoryBytes && memory.appBytes > 0 && memory.usedBytes < memory.totalBytes)
        let sample = #"{"pcpu_usage":[3000,0.5],"ecpu_usage":[1000,0.1],"gpu_usage":[400,0.2],"all_power":12.34,"soc":{"chip_name":"M1","pcpu_cores":8,"ecpu_cores":2},"temp":{"cpu_temp_avg":41.6},"fans":[{"rpm":1200}]}"#
        let hardware = try #require(parseMacmon(sample))
        #expect(hardware.p.pct == 50 && hardware.power.totalW == 12.3 && hardware.tempC.cpu == 42 && hardware.fansRpm == 1200)
        #expect(parseMacmon("not json") == nil && parseMacmon("{}") == nil)
    }
}

private final class Counter: @unchecked Sendable {
    private let lock = NSLock()
    private var count = 0
    func next() -> Int {
        lock.withLock {
            count += 1
            return count
        }
    }
}
