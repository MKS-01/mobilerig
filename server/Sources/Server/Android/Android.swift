// Android emulators on this rig, run as the user mobilerigd runs as (_mobilerig). Device actions go through the
// SDK's adb, whose server listens on the rig's loopback only.
import Darwin
import Foundation
import MobileRigShared

public final class AndroidDevices: DeviceManager, @unchecked Sendable {
    private let home: String
    private let sdk: String
    private let box: Int
    private let bootTimeout: TimeInterval
    private let stopTimeout: TimeInterval
    /// What each emulator took when last measured.
    private let notes: Kept<Int>
    private let images: AndroidImages
    private let java: String
    private let changing: ChangeLock
    private let models: Shared<[Model]>
    private let measured: Shared<[pid_t: ProcessStat]>
    private let lock = NSLock()
    /// Only what mobilerigd is in the middle of; everything else is read from the system.
    private var transient: [String: Device.State] = [:]
    /// Emulators started here that are not up yet, so that they can be stopped before they say they are there.
    private var starting: [String: Child] = [:]
    private let reverses = Reverses()

    private var adb: String { "\(sdk)/platform-tools/adb" }

    /// `notes` is the file that keeps what each emulator took, by its key: a new one with an old name starts afresh.
    public convenience init(
        home: String, sdk: String, box: Int, notes: String? = nil, java: String = "", bootTimeout: TimeInterval = 180,
        stopTimeout: TimeInterval = 30, images: String? = nil
    ) {
        self.init(
            home: home, sdk: sdk, box: box, notes: notes, java: java, bootTimeout: bootTimeout, stopTimeout: stopTimeout,
            images: images, fetch: curl)
    }

    init(
        home: String, sdk: String, box: Int, notes: String?, java: String, bootTimeout: TimeInterval, stopTimeout: TimeInterval,
        images folder: String? = nil, fetch: @escaping Fetch
    ) {
        self.notes = Kept(path: notes)
        self.java = java
        images = AndroidImages(sdk: sdk, folder: folder ?? "\(home)/android-images", fetch: fetch)
        changing = ChangeLock(path: "\(home)/.android/mobilerig.lock")
        models = Shared(age: 3600) { avdModels(avdmanager(["list", "device"], home: home, sdk: sdk, java: java)) }
        // Waited for, however slow: the memory limit counts on it, and with no panel open the last one can be hours old.
        measured = Shared(age: readingSeconds, patience: 60) { processStats(runningEmulators(home).map(\.pid)) }
        (self.home, self.sdk, self.box, self.bootTimeout, self.stopTimeout) = (home, sdk, box, bootTimeout, stopTimeout)
    }

    private func running(_ avd: String) -> RunningEmulator? { runningEmulators(home).first { $0.avd == avd } }
    private func serial(_ e: RunningEmulator) -> String { "emulator-\(e.consolePort ?? Endpoints.Port.emulators.lowerBound)" }
    private func known(_ avd: String) -> Bool { isAvdName(avd) && listAvds(home).contains { $0.avd == avd } }
    private func state(of avd: String) -> Device.State? { lock.withLock { transient[avd] } }

    /// Claims a device for booting or stopping; false when it is busy already.
    private func claim(_ avd: String, _ state: Device.State, unless: [Device.State]) -> Bool {
        lock.withLock {
            if let now = transient[avd], unless.contains(now) { return false }
            transient[avd] = state
            return true
        }
    }

    /// What people call it, which is not always its id.
    private func title(_ avd: String) -> String { listAvds(home).first { $0.avd == avd }?.name ?? avd }

    private func release(_ avd: String) { _ = lock.withLock { transient.removeValue(forKey: avd) } }

    public func list() -> [Device] {
        let live = Set(runningEmulators(home).map(\.avd)), elsewhere = emulatorsElsewhere(home)
        return listAvds(home).map { a in
            Device(
                avd: a.avd, name: a.name, platform: .android, api: a.api, abi: a.abi,
                state: state(of: a.avd) ?? (live.contains(a.avd) ? .running : .off),
                detail: elsewhere.contains(a.avd) ? "Open in Android Studio" : nil, postures: a.postures,
                tablet: a.isTablet ? true : nil)
        }
    }

    public func memory() -> [DeviceMemory] {
        let live = runningEmulators(home)
        let stats = live.isEmpty ? [:] : measured.get() ?? [:]
        return listAvds(home).map { a in
            let e = live.first { $0.avd == a.avd }
            let stat = state(of: a.avd) == nil ? e.flatMap { stats[$0.pid] } : nil
            let settled = stat.flatMap { ($0.upS ?? 0) >= settleSeconds ? $0.memBytes : nil }
            if let bytes = settled.flatMap(memorable), let key = key(a.avd) { notes.change(key) { _ in bytes } }
            return DeviceMemory(
                avd: a.avd, name: a.name, running: e != nil, usedBytes: settled,
                configuredBytes: emulatorRAM(avdConfig(home, a.avd)), expectedBytes: key(a.avd).flatMap { notes[$0] })
        }
    }

    public func workloads() -> [Workload] {
        let live = runningEmulators(home)
        let stats = live.isEmpty ? [:] : measured.get() ?? [:]
        let avds = listAvds(home)
        return live.map { e in
            let stat = stats[e.pid]
            return Workload(
                id: e.avd, name: avds.first { $0.avd == e.avd }?.name ?? e.avd, kind: .emulator, state: .running,
                memBytes: stat?.memBytes ?? key(e.avd).flatMap { notes[$0] } ?? 0, cpuPct: stat.map { Int($0.cpuPct.rounded()) },
                gpuPct: nil,  // macOS does not attribute GPU time to a process without root
                upS: stat?.upS)
        }
    }

    public func boot(_ avd: String, whole _: Bool) -> ActionResult {
        guard known(avd) else { return .fail("No device named \(avd) on this rig.") }
        guard !emulatorsElsewhere(home).contains(avd) else {
            return .fail("\(title(avd)) is open in Android Studio. Stop it there first.")
        }
        guard running(avd) == nil, claim(avd, .booting, unless: [.booting, .stopping]) else {
            return .fail("\(title(avd)) is already running.")
        }
        let used = runningEmulators(home).compactMap(\.consolePort)
        guard let ports = freePorts(used), let arguments = emulatorArguments(avd, ports) else {
            release(avd)
            return .fail("No free emulator port on this rig.")
        }
        var env = ProcessInfo.processInfo.environment
        (env["ANDROID_SDK_ROOT"], env["ANDROID_HOME"]) = (sdk, sdk)
        // The rig's own window may be deleting it at this moment.
        let started = changing.hold { () -> (child: Child, addedKeyboard: Bool)? in
            guard known(avd) else { return nil }
            // Read at boot only, so it is set here.
            let added = withKeyboard(avdConfig(home, avd)).map {
                (try? $0.write(toFile: avdConfigPath(home, avd), atomically: true, encoding: .utf8)) != nil
            } ?? false
            // A group of its own and nothing of ours open: the emulator outlives a mobilerigd restart.
            return (try? Child(["\(sdk)/emulator/emulator"] + arguments, env: env)).map { ($0, added) }
        }
        guard let (child, addedKeyboard) = started else {
            release(avd)
            return .fail("The rig could not start its emulator. Press Check again in Settings on the rig.")
        }
        lock.withLock { starting[avd] = child }
        Thread.detachNewThread { [self] in
            defer { lock.withLock { if starting[avd] === child { starting[avd] = nil } } }
            let up = waitFor(bootTimeout) {
                if child.exitCode != nil { return true }
                guard let e = running(avd) else { return false }
                let r = Adb.run(adb, serial(e), ["shell", "getprop sys.boot_completed"], timeout: 30)
                return r.ok && r.text.trimmingCharacters(in: .whitespaces) == "1"
            }
            // With a keyboard attached Android hides its own: keep it on screen. Once, so a later choice stays.
            if up, addedKeyboard, child.exitCode == nil, let e = running(avd) {
                _ = Adb.run(adb, serial(e), ["shell", "settings put secure show_ime_with_hard_keyboard 1"], timeout: 30)
            }
            // Killed at the limit: a half-booted emulator would hold its memory for nothing.
            if !up { end(child) }
            release(avd)
        }
        return .done("Booting \(title(avd)).")
    }

    public func stop(_ avd: String) -> ActionResult {
        let name = title(avd)
        guard let e = running(avd) else {
            // Booting, and not yet heard from. Its boot sees it end and lets the device go.
            guard let child = lock.withLock({ starting[avd] }), claim(avd, .stopping, unless: [.stopping]) else {
                return .fail("\(name) is not running.")
            }
            Thread.detachNewThread { [self] in end(child) }
            return .done("Stopping \(name).")
        }
        guard claim(avd, .stopping, unless: [.stopping]) else { return .fail("\(name) is already stopping.") }
        Thread.detachNewThread { [self] in
            defer { release(avd) }
            func gone() -> Bool { running(avd)?.pid != e.pid }
            let asked = Adb.run(adb, serial(e), ["emu", "kill"], timeout: 30)
            let left = asked.ok && waitFor(stopTimeout, gone)
            // One that hangs or no longer listens would keep its gigabytes until the rig restarts.
            if !left && !gone() {
                FileHandle.standardError.write(Data("mobilerigd: \(avd) did not shut down; killing it\n".utf8))
                kill(e.pid, SIGKILL)
                _ = waitFor(5, gone)
            }
        }
        return .done("Stopping \(name).")
    }

    /// Asks an emulator of ours to end, and ends it when it does not.
    private func end(_ child: Child) {
        child.signal(SIGTERM)
        if child.wait(10) == nil { child.signal(SIGKILL) }
    }

    public func reach(_ ports: Set<Int>) {
        guard !ports.isEmpty || !reverses.isEmpty else { return }
        // One that is booting has no adb to ask yet.
        let up = runningEmulators(home).filter { state(of: $0.avd) == nil }
        reverses.settle(adb, up.map { ("\($0.avd) \($0.pid)", serial($0)) }, ports)
    }

    // MARK: Adding and deleting

    public func catalog() -> Catalog {
        var out = Catalog()
        // A new AVD starts from an image in the SDK, which setup puts there.
        guard images.base != nil, let models = models.get() else { return out }
        let systems = images.systems()
        out.systems = systems.systems
        out.models = models.map { model in
            var model = model
            model.systems = systems.systems.map(\.id)
            return model
        }
        (out.freeBytes, out.isPartial) = (freeDisk(home), systems.isPartial ? true : nil)
        return out
    }

    public func create(_ new: NewDevice, _ making: Making) -> ActionResult {
        let offer = catalog()
        guard offer.models.contains(where: { $0.id == new.model }), let system = offer.systems.first(where: { $0.id == new.system }),
            let base = images.base
        else { return .fail("This rig can't make that device.") }
        if let why = nameTaken(new.name) { return why }
        let free = freeDisk(home)
        guard free >= system.diskBytes else {
            return .fail("\(new.name) needs about \(gigabytes(system.diskBytes)) and the rig has \(gigabytes(free)) free.")
        }
        return images.lock.hold {
            if let why = images.bring(new.system, making) { return .fail(why) }
            return changing.hold { make(new, from: base, making) }
        }
    }

    private func nameTaken(_ name: String) -> ActionResult? {
        listAvds(home).contains { $0.name.caseInsensitiveCompare(name) == .orderedSame }
            ? .fail("There is already a device called \(name). Give this one another name.") : nil
    }

    /// With `changing` held. avdmanager knows only the SDK's own images, so the AVD is made from one of those and
    /// then pointed at the image it is to run.
    private func make(_ new: NewDevice, from base: String, _ making: Making) -> ActionResult {
        if let why = nameTaken(new.name) { return why }
        if making.isCanceled { return .fail("Canceled.") }
        guard let image = images.path(of: new.system) else { return .fail("\(androidName(new.system)) is no longer on this rig. Try again.") }
        let avds = "\(home)/.android/avd"
        try? FileManager.default.createDirectory(atPath: avds, withIntermediateDirectories: true)
        let avd = freeAvdName(new.name) { FileManager.default.fileExists(atPath: "\(avds)/\($0).avd") || FileManager.default.fileExists(atPath: "\(avds)/\($0).ini") }
        let made = avdmanager(
            ["create", "avd", "-n", avd, "-d", new.model, "-k", "system-images;\(base);google_apis_playstore;arm64-v8a"],
            home: home, sdk: sdk, java: java)
        let text = avdConfig(home, avd)
        let ready = pointed(text, at: image, new.system, named: new.name)
        // Google's tools read the version here, beside the folder.
        let beside = "\(avds)/\(avd).ini"
        if let said = try? String(contentsOfFile: beside, encoding: .utf8) {
            try? said.replacing(#/(?m)^target=.*$/#, with: "target=\(new.system)").write(toFile: beside, atomically: true, encoding: .utf8)
        }
        guard made.ok, !text.isEmpty, (try? ready.write(toFile: avdConfigPath(home, avd), atomically: true, encoding: .utf8)) != nil else {
            remove(avd)
            return .fail("The rig's Android tools could not make \(new.name). Press Check again in Settings on the rig.")
        }
        return .done("Created \(new.name).")
    }

    /// The folder's own number is in it: another AVD with the same name has a new one.
    private func key(_ avd: String) -> String? {
        var info = stat()
        guard isAvdName(avd), lstat("\(home)/.android/avd/\(avd).avd", &info) == 0 else { return nil }
        return identityKey("\(avd) \(info.st_ino) \(info.st_birthtimespec.tv_sec)")
    }

    /// The downloaded versions that AVDs run, leaving one AVD out. Nil when a config can't be read: any might be in use.
    private func used(without avd: String? = nil) -> Set<String>? {
        var used: Set<String> = []
        guard let names = try? FileManager.default.contentsOfDirectory(atPath: "\(home)/.android/avd") else { return nil }
        for name in names where name.hasSuffix(".avd") && name != avd.map({ "\($0).avd" }) {
            let text = avdConfig(home, String(name.dropLast(4)))
            guard text.contains("image.sysdir.1") else { return nil }
            if let id = images.brought(text) { used.insert(id) }
        }
        return used
    }

    /// The version mobilerigd downloaded for this AVD, when no other AVD runs it.
    private func onlyUser(_ avd: String) -> String? {
        guard let id = images.brought(avdConfig(home, avd)), let others = used(without: avd) else { return nil }
        return others.contains(id) ? nil : id
    }

    /// Clears what a server that was stopped halfway left behind.
    public func tidy() {
        images.tidy()
        changing.holdIfFree {
            let avds = "\(home)/.android/avd"
            for name in (try? FileManager.default.contentsOfDirectory(atPath: avds)) ?? [] where name.hasPrefix(".deleted-") {
                try? FileManager.default.removeItem(atPath: "\(avds)/\(name)")
            }
        }
    }

    public func belongings(_ avd: String) -> Belongings? {
        guard known(avd), let key = key(avd) else { return nil }
        let system = onlyUser(avd)
        let own = diskUse("\(home)/.android/avd/\(avd).avd")
        let bytes = own.map { $0 + (system.flatMap { diskUse("\(images.folder)/\($0)") } ?? 0) }
        return Belongings(bytes: bytes, key: key, system: system.map(androidName))
    }

    public func delete(_ avd: String, key wanted: String) -> ActionResult {
        guard let name = listAvds(home).first(where: { $0.avd == avd })?.name, key(avd) == wanted else {
            return .fail("That device has changed. Look at it again before you delete it.")
        }
        guard !emulatorsElsewhere(home).contains(avd) else {
            return .fail("\(name) is open in Android Studio. Stop it there first.")
        }
        if running(avd) != nil {
            _ = stop(avd)
            guard waitFor(stopTimeout + 10, every: 0.5, { running(avd) == nil && state(of: avd) == nil }) else {
                return .fail("\(name) did not stop, so it was not deleted.")
            }
        }
        // Nothing boots it from here on.
        guard claim(avd, .stopping, unless: [.booting, .stopping]) else {
            return .fail("\(name) is still booting. Stop it, or wait a moment.")
        }
        defer { release(avd) }
        return changing.hold {
            guard running(avd) == nil, key(avd) == wanted else { return .fail("\(name) has just changed, so it was not deleted.") }
            // The other mobilerigd may have started it, and an emulator says so itself only after a moment.
            guard !Child.run(["/usr/bin/pgrep", "-f", "--", "-avd \(avd) -no-window"], timeout: 10).ok else {
                return .fail("\(name) is still booting. Stop it, or wait a moment.")
            }
            guard remove(avd) else { return .fail("\(name) could not be deleted.") }
            notes.forget(wanted)
            // One being added may be about to use it: then it stays until the next delete.
            images.lock.holdIfFree { if let used = used() { images.dropUnused(used.contains) } }
            return .done("Deleted \(name).")
        }
    }

    /// Its folder first gets a name that no list shows, so it is there whole or not at all.
    @discardableResult
    private func remove(_ avd: String) -> Bool {
        guard isAvdName(avd) else { return false }
        let folder = "\(home)/.android/avd", gone = "\(folder)/.deleted-\(UUID().uuidString)"
        let moved = rename("\(folder)/\(avd).avd", gone) == 0
        guard moved || errno == ENOENT else { return false }
        unlink("\(folder)/\(avd).ini")
        return !moved || (try? FileManager.default.removeItem(atPath: gone)) != nil
    }

    public func open(_ avd: String) throws -> DeviceSession? {
        guard let e = running(avd), state(of: avd) == nil else { return nil }
        guard let panel = EmulatorInput.panel(port: e.grpcPort, token: e.grpcToken) else {
            throw OpenError("The emulator is not answering yet. Try again in a moment.")
        }
        let screen = EmulatorScreen(port: e.grpcPort, token: e.grpcToken, box: box, panel: panel)
        let input = EmulatorInput(port: e.grpcPort, token: e.grpcToken, panel: panel) { screen.frameShape }
        let (adb, serial) = (self.adb, self.serial(e))
        let keys = DispatchQueue(label: "mobilerig.keys", qos: .userInteractive)
        return DeviceSession(
            start: { screen.start(frame: $0, failed: $1) },
            log: { logcat(adb, serial, line: $0) },
            touch: { input.touch(id: $0, x: $1, y: $2, down: $3) },
            key: { key in
                guard let arguments = Adb.navigationArguments(key) else { return input.key(key) }
                keys.async {
                    if !Adb.run(adb, serial, arguments, timeout: 10).ok {
                        FileHandle.standardError.write(Data("emulator key failed: \(key)\n".utf8))
                    }
                }
            },
            actions: EmulatorActions(home: home, avd: avd, adb: adb, serial: serial, input: input),
            close: { screen.stop() },
            tune: { screen.tune($0, key: $1) })
    }

    public func install(_ avd: String, path: String) -> ActionResult {
        guard let e = running(avd), state(of: avd) == nil else { return .fail("\(title(avd)) is not running. Boot it first.") }
        // -r replaces an installed copy, -t allows debug (test-only) builds.
        let r = Adb.run(adb, serial(e), ["install", "-r", "-t", path])
        return r.ok ? .done("Installed on \(title(avd)).") : Adb.installFailure(r, path: path)
    }
}

private struct EmulatorActions: DeviceActions {
    let home: String
    let avd: String
    let adb: String
    let serial: String
    let input: EmulatorInput

    func rotate(landscape: Bool) -> ActionResult {
        input.rotate(landscape: landscape)
            ? .done("Rotated to \(landscape ? "landscape" : "portrait").") : .fail("The emulator did not turn.")
    }

    func posture(_ to: Posture) -> ActionResult {
        guard let found = listAvds(home).first(where: { $0.avd == avd }), found.postures?.contains(to) == true,
            input.posture(to)
        else { return .fail("This device does not fold that way.") }
        let word = [Posture.closed: "Folded", .half: "Half-opened", .open: "Unfolded"]
        // The picture barely changes between half and open, so report what Android says.
        Thread.sleep(forTimeInterval: 0.6)
        let r = Child.run([adb, "-s", serial, "shell", "dumpsys device_state"], timeout: 30)
        let state = r.text.firstMatch(of: #/mCommittedState=.*?name='([A-Z_]+)'/#).map { String($0.1) }
        return .done("\(word[to]!) \(found.name).\(state.map { " Android reports \($0)." } ?? "")")
    }

    func openURL(_ url: String) -> ActionResult { Adb.open(adb, serial, url: url) }
    func app(_ action: AppAction, _ package: String) -> ActionResult { Adb.app(adb, serial, action, package, word: "device") }
    func launch(_ package: String, with words: [String]) -> ActionResult { Adb.launch(adb, serial, package, words, word: "device") }
}
