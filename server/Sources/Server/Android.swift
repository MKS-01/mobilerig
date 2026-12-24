// Android emulators on this rig, run as the user mobilerigd runs as (_mobilerig). Device actions go through the
// SDK's adb, whose server listens on the rig's loopback only.
import Darwin
import Foundation

/// The emulator's posture numbers (Posture.PostureValue in emulator_controller.proto).
func postureValue(_ posture: Posture) -> Int {
    switch posture {
    case .closed: 1
    case .half: 2
    case .open: 3
    }
}

// MARK: adb

// `adb shell` joins its arguments into one device shell command line, so every value is checked against
// a strict pattern here (again: the wire checks first) and then single-quoted.
enum Adb {
    private static func isPackage(_ text: String) -> Bool {
        matches(text, #/[a-zA-Z][a-zA-Z0-9_]*(\.[a-zA-Z][a-zA-Z0-9_]*)+/#)
    }

    private static func quote(_ text: String) -> String { "'\(text.replacingOccurrences(of: "'", with: "'\\''"))'" }

    /// The arguments for one action, or nil when a value fails its pattern.
    static func appArguments(_ action: AppAction, _ package: String) -> [String]? {
        guard isPackage(package) else { return nil }
        return switch action {
        case .launch: ["shell", "monkey -p \(quote(package)) -c android.intent.category.LAUNCHER 1"]
        case .stop: ["shell", "am force-stop \(quote(package))"]
        case .clear: ["shell", "pm clear \(quote(package))"]
        case .uninstall: ["uninstall", package]
        }
    }

    /// Back, Home and Recents go through adb: the emulator's gRPC sends them as keyboard keys, which an
    /// AVD with hw.keyboard=no silently drops. Nil for any other key.
    static func navigationArguments(_ key: String) -> [String]? {
        let codes = ["GoBack": "KEYCODE_BACK", "GoHome": "KEYCODE_HOME", "AppSwitch": "KEYCODE_APP_SWITCH"]
        return codes[key].map { ["shell", "input keyevent \($0)"] }
    }

    static func urlArguments(_ url: String) -> [String]? {
        guard Name.isURL(url) else { return nil }
        return ["shell", "am start -a android.intent.action.VIEW -d \(quote(url))"]
    }

    /// Runs adb for one device and reports success in a line the user can read.
    static func run(_ adb: String, _ serial: String, _ arguments: [String], timeout: TimeInterval = 180) -> ActionResult {
        let r = Child.run([adb, "-s", serial] + arguments, timeout: timeout)
        let text = "\(r.text)\n\(r.errorText)".trimmingCharacters(in: .whitespacesAndNewlines)
        // am, pm and monkey often exit 0 on failure; their output says what happened.
        let failed = !r.ok || text.contains(#/(?i)Error|Exception|No activities found|Unknown package|Failure|not found/#)
        return ActionResult(ok: !failed, text: (text.split(separator: "\n").last.map(String.init) ?? "").cut(to: 300))
    }

    /// App actions the same way for an emulator and a phone on USB; `word` is what to call it.
    static func app(_ adb: String, _ serial: String, _ action: AppAction, _ package: String, word: String) -> ActionResult {
        guard let arguments = appArguments(action, package) else { return .fail("That package name is not allowed.") }
        let r = run(adb, serial, arguments)
        let verb = [AppAction.launch: "Launched", .stop: "Stopped", .clear: "Cleared data for", .uninstall: "Uninstalled"]
        if r.ok { return .done("\(verb[action]!) \(package).") }
        // monkey and pm print internals when the app is missing; say it plainly instead.
        let missing = r.text.contains(#/(?i)No activities found|Unknown package|not installed|DELETE_FAILED_INTERNAL|LAUNCHER/#)
        return missing ? .fail("\(package) is not installed on this \(word).") : r
    }

    static func open(_ adb: String, _ serial: String, url: String) -> ActionResult {
        guard let arguments = urlArguments(url) else { return .fail("That URL is not allowed.") }
        let r = run(adb, serial, arguments)
        return r.ok ? .done("Opened \(url)") : r
    }

    /// adb names the file it failed on; that path is the rig's, so only the reason goes out.
    static func installFailure(_ r: ActionResult, path: String) -> ActionResult {
        let code = r.text.firstMatch(of: #/Failure \[[A-Z0-9_]+[^\]]*\]/#).map { String($0.0) }
        return .fail("Install failed: \(code ?? r.text.replacingOccurrences(of: path, with: "the build"))")
    }
}

// MARK: logcat

// `adb logcat -v epoch`:  "  1734412345.123  1234  1256 I Tag     : message"
/// One line, or nil for a header ("--------- beginning of main").
func parseLogcat(_ raw: String) -> LogLine? {
    guard let m = raw.wholeMatch(of: #/\s*(\d+)\.(\d{3})\s+(\d+)\s+\d+\s+([VDIWEF])\s+(.*?)\s*: (.*)/#),
        let seconds = Int(m.1), let millis = Int(m.2), let pid = Int(m.3), let level = LogLine.Level(rawValue: String(m.4))
    else { return nil }
    return LogLine(t: seconds * 1000 + millis, level: level, tag: String(m.5), pid: pid, msg: String(m.6))
}

/// The device's log from now on, until the returned process is ended.
func logcat(_ adb: String, _ serial: String, line: @escaping (LogLine) -> Void) -> Child? {
    guard let child = try? Child([adb, "-s", serial, "logcat", "-v", "epoch", "-T", "1"], output: .pipe) else { return nil }
    var lines = Lines()
    child.stream { piece in
        lines.push(piece) { if let parsed = parseLogcat($0) { line(parsed) } }
    }
    return child
}

// MARK: AVDs

/// One Android virtual device on disk, before anything about it is running.
struct Avd {
    var avd: String
    var name: String
    var api: Int?
    var abi: String?
    /// Only on a foldable: the postures its hinge sensor defines.
    var postures: [Posture]?
}

private func ini(_ text: String) -> [String: String] {
    var out: [String: String] = [:]
    for line in text.split(separator: "\n") {
        guard let equals = line.firstIndex(of: "=") else { continue }
        out[line[..<equals].trimmingCharacters(in: .whitespaces)] =
            line[line.index(after: equals)...].trimmingCharacters(in: .whitespaces)
    }
    return out
}

/// One AVD's config.ini: its display name, API level and ABI.
func parseAvdConfig(_ avd: String, _ text: String) -> Avd {
    let values = ini(text)
    let api = values["image.sysdir.1"]?.firstMatch(of: #/android-(\d+)/#).flatMap { Int($0.1) }
    // A device id like pixel_9_pro_fold reads better as "Pixel 9 Pro Fold".
    let fromID = (values["hw.device.name"] ?? "").split(separator: "_")
        .map { $0.prefix(1).uppercased() + $0.dropFirst() }.joined(separator: " ")
    let display = [values["avd.ini.displayname"], fromID, avd].compactMap { $0 }.first { !$0.isEmpty } ?? avd
    let postures =
        values["hw.sensor.hinge"] == "yes"
        ? (values["hw.sensor.posture_list"] ?? "").split(separator: ",").compactMap { part -> Posture? in
            let number = Int(part.trimmingCharacters(in: .whitespaces))
            return [Posture.closed, .half, .open].first { postureValue($0) == number }
        } : []
    return Avd(
        avd: avd, name: display.replacingOccurrences(of: "_", with: " ").cut(to: 64), api: api,
        abi: values["abi.type"].flatMap { $0.isEmpty ? nil : $0.cut(to: 32) }, postures: postures.isEmpty ? nil : postures)
}

/// hw.ramSize from config.ini ("2048", "2048M" or "2G"), in bytes.
func parseRamSize(_ text: String) -> Int? {
    guard let m = text.firstMatch(of: #/(?im)^hw\.ramSize[ \t]*=[ \t]*(\d+)[ \t]*([MG]?)B?[ \t]*\r?$/#), let n = Int(m.1)
    else { return nil }
    return n * 1024 * 1024 * (m.2.uppercased() == "G" ? 1024 : 1)
}

/// config.ini with the keyboard on, or nil when there is nothing to change. avdmanager leaves it off,
/// and the emulator then drops every key sent to it.
func withKeyboard(_ text: String) -> String? {
    guard !text.isEmpty, ini(text)["hw.keyboard"] != "yes" else { return nil }
    let others = text.split(separator: "\n").filter {
        $0.split(separator: "=").first?.trimmingCharacters(in: .whitespaces) != "hw.keyboard"
    }
    return (others.map(String.init) + ["hw.keyboard=yes"]).joined(separator: "\n") + "\n"
}

private func isAvdName(_ text: String) -> Bool { Name.isDevice(text) }

private func configPath(_ home: String, _ avd: String) -> String { "\(home)/.android/avd/\(avd).avd/config.ini" }

private func config(_ home: String, _ avd: String) -> String {
    (try? String(contentsOfFile: configPath(home, avd), encoding: .utf8)) ?? ""
}

/// The AVDs in <home>/.android/avd, by folder: <name>.avd/config.ini.
func listAvds(_ home: String) -> [Avd] {
    let folders = (try? FileManager.default.contentsOfDirectory(atPath: "\(home)/.android/avd")) ?? []
    return folders.filter { $0.hasSuffix(".avd") }.map { String($0.dropLast(4)) }.filter(isAvdName)
        .map { parseAvdConfig($0, config(home, $0)) }
        .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
}

/// Console port n gives serial emulator-n and adb port n+1; the emulator wants it even.
struct EmulatorPorts: Equatable {
    var console: Int
    var grpc: Int
}

/// Headless, drawn by the Mac's GPU: in software a touch takes twice as long to show. gRPC needs the
/// per-boot token, and every port stays on loopback.
func emulatorArguments(_ avd: String, _ ports: EmulatorPorts) -> [String]? {
    guard isAvdName(avd), ports.console % 2 == 0, (5554...5682).contains(ports.console) else { return nil }
    return [
        "-avd", avd, "-no-window", "-no-audio", "-no-boot-anim", "-gpu", "host",
        "-port", String(ports.console), "-grpc", String(ports.grpc), "-grpc-use-token",
    ]
}

/// The first free console port pair, given the ones in use.
func freePorts(_ used: [Int]) -> EmulatorPorts? {
    stride(from: 5554, through: 5682, by: 2).first { !used.contains($0) }
        .map { EmulatorPorts(console: $0, grpc: 8554 + ($0 - 5554)) }
}

// MARK: What is running

/// What a running emulator publishes about itself: its gRPC port and per-run token.
struct RunningEmulator {
    var avd: String
    var grpcPort: Int
    var grpcToken: String
    var consolePort: Int?
    var pid: pid_t = 0
}

/// One pid_<n>.ini discovery file; nil when it has no gRPC endpoint.
func parseDiscovery(_ text: String) -> RunningEmulator? {
    let values = ini(text)
    guard let port = values["grpc.port"].flatMap({ Int($0) }), port > 0, let token = values["grpc.token"], !token.isEmpty,
        let avd = values["avd.name"] ?? values["avd.id"]
    else { return nil }
    let serial = values["port.serial"].flatMap { Int($0) }.flatMap { $0 > 0 ? $0 : nil }
    return RunningEmulator(avd: avd, grpcPort: port, grpcToken: token, consolePort: serial)
}

/// Running emulators for this user. Each run writes a discovery file, and its token changes every boot.
func runningEmulators(_ home: String) -> [RunningEmulator] {
    let folder = "\(home)/Library/Caches/TemporaryItems/avd/running"
    let files = (try? FileManager.default.contentsOfDirectory(atPath: folder)) ?? []
    return files.compactMap { file in
        // A crashed emulator leaves its file behind; only a live process counts.
        guard let m = file.wholeMatch(of: #/pid_(\d+)\.ini/#), let pid = pid_t(m.1), kill(pid, 0) == 0 || errno == EPERM,
            let text = try? String(contentsOfFile: "\(folder)/\(file)", encoding: .utf8), var found = parseDiscovery(text)
        else { return nil }
        found.pid = pid
        return found
    }
}

// MARK: The manager

public final class AndroidDevices: DeviceManager, @unchecked Sendable {
    private let home: String
    private let sdk: String
    private let box: Int
    private let bootTimeout: TimeInterval
    private let stopTimeout: TimeInterval
    /// What each emulator took when last measured.
    private let notes: Kept<Int>
    private let lock = NSLock()
    /// Only what mobilerigd is in the middle of; everything else is read from the system.
    private var transient: [String: Device.State] = [:]

    private var adb: String { "\(sdk)/platform-tools/adb" }

    /// `notes` is the file that keeps what each emulator took.
    public init(
        home: String, sdk: String, box: Int, notes: String? = nil, bootTimeout: TimeInterval = 180, stopTimeout: TimeInterval = 30
    ) {
        self.notes = Kept(path: notes)
        (self.home, self.sdk, self.box, self.bootTimeout, self.stopTimeout) = (home, sdk, box, bootTimeout, stopTimeout)
    }

    private func running(_ avd: String) -> RunningEmulator? { runningEmulators(home).first { $0.avd == avd } }
    private func serial(_ e: RunningEmulator) -> String { "emulator-\(e.consolePort ?? 5554)" }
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

    private func release(_ avd: String) { _ = lock.withLock { transient.removeValue(forKey: avd) } }

    public func list() -> [Device] {
        let live = Set(runningEmulators(home).map(\.avd))
        return listAvds(home).map { a in
            Device(
                avd: a.avd, name: a.name, platform: .android, api: a.api, abi: a.abi,
                state: state(of: a.avd) ?? (live.contains(a.avd) ? .running : .off), postures: a.postures)
        }
    }

    public func memory() -> [DeviceMemory] {
        let live = runningEmulators(home)
        let stats = processStats(live.map(\.pid))
        return listAvds(home).map { a in
            let e = live.first { $0.avd == a.avd }
            let stat = state(of: a.avd) == nil ? e.flatMap { stats[$0.pid] } : nil
            let settled = stat.flatMap { ($0.upS ?? 0) >= settleSeconds ? $0.memBytes : nil }
            if let bytes = settled.flatMap(memorable) { notes.change(a.avd) { _ in bytes } }
            return DeviceMemory(
                avd: a.avd, name: a.name, running: e != nil, usedBytes: settled,
                configuredBytes: parseRamSize(config(home, a.avd)), expectedBytes: notes[a.avd])
        }
    }

    public func workloads() -> [Workload] {
        let live = runningEmulators(home)
        let stats = processStats(live.map(\.pid))
        let avds = listAvds(home)
        return live.map { e in
            let stat = stats[e.pid]
            return Workload(
                id: e.avd, name: avds.first { $0.avd == e.avd }?.name ?? e.avd, kind: .emulator, state: .running,
                memBytes: stat?.memBytes ?? notes[e.avd] ?? 0, cpuPct: stat.map { Int($0.cpuPct.rounded()) },
                gpuPct: nil,  // macOS does not attribute GPU time to a process without root
                upS: stat?.upS)
        }
    }

    public func boot(_ avd: String, whole _: Bool) -> ActionResult {
        guard known(avd) else { return .fail("No device named \(avd) on this rig.") }
        guard running(avd) == nil, claim(avd, .booting, unless: [.booting, .stopping]) else {
            return .fail("\(avd) is already running.")
        }
        let used = runningEmulators(home).compactMap(\.consolePort)
        guard let ports = freePorts(used), let arguments = emulatorArguments(avd, ports) else {
            release(avd)
            return .fail("No free emulator port on this rig.")
        }
        var env = ProcessInfo.processInfo.environment
        (env["ANDROID_SDK_ROOT"], env["ANDROID_HOME"]) = (sdk, sdk)
        // Read at boot only, so it is set here.
        let addedKeyboard = withKeyboard(config(home, avd)).map {
            (try? $0.write(toFile: configPath(home, avd), atomically: true, encoding: .utf8)) != nil
        } ?? false
        // A group of its own and nothing of ours open: the emulator outlives a mobilerigd restart.
        guard let child = try? Child(["\(sdk)/emulator/emulator"] + arguments, env: env) else {
            release(avd)
            return .fail("The rig could not start its emulator. Press Check every step again on the rig.")
        }
        Thread.detachNewThread { [self] in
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
            release(avd)
            if !up { child.signal(SIGTERM) }
        }
        return .done("Booting \(avd).")
    }

    public func stop(_ avd: String) -> ActionResult {
        guard let e = running(avd), claim(avd, .stopping, unless: [.stopping]) else { return .fail("\(avd) is not running.") }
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
        return .done("Stopping \(avd).")
    }

    public func open(_ avd: String) throws -> DeviceSession? {
        guard let e = running(avd), state(of: avd) == nil else { return nil }
        guard let panel = EmulatorInput.panel(port: e.grpcPort, token: e.grpcToken) else {
            throw OpenError("The emulator is not answering yet. Try again in a moment.")
        }
        let screen = EmulatorScreen(port: e.grpcPort, token: e.grpcToken, box: box, panel: panel)
        let input = EmulatorInput(port: e.grpcPort, token: e.grpcToken, panel: panel) { screen.frameShape }
        let (adb, serial) = (self.adb, self.serial(e))
        let logs = Held<Child>()
        let keys = DispatchQueue(label: "mobilerig.keys", qos: .userInteractive)
        return DeviceSession(
            start: { frame, failed, log in
                screen.start(frame: frame, failed: failed)
                logs.set(logcat(adb, serial, line: log))
            },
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
            close: {
                screen.stop()
                logs.end()?.signalGroup(SIGKILL)
            })
    }

    public func install(_ avd: String, path: String) -> ActionResult {
        guard let e = running(avd), state(of: avd) == nil else { return .fail("\(avd) is not running. Boot it first.") }
        // -r replaces an installed copy, -t allows debug (test-only) builds.
        let r = Adb.run(adb, serial(e), ["install", "-r", "-t", path])
        return r.ok ? .done("Installed on \(avd).") : Adb.installFailure(r, path: path)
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
}

/// Something set once a session starts and taken when it closes, whichever comes first.
final class Held<Value>: @unchecked Sendable {
    private let lock = NSLock()
    private var value: Value?
    private var over = false
    private var late: ((Value) -> Void)?

    init(ifLate: ((Value) -> Void)? = nil) { late = ifLate }

    func set(_ new: Value?) {
        let tooLate = lock.withLock {
            if !over { value = new }
            return over
        }
        if tooLate, let new { (late ?? { ($0 as? Child)?.signalGroup(SIGKILL) })(new) }
    }

    func end() -> Value? {
        lock.withLock {
            over = true
            defer { value = nil }
            return value
        }
    }
}
