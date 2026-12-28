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
/// One line, or nil for a header ("--------- beginning of main"). By hand: a phone can log thousands of
/// lines a second, and a pattern took 50 µs for each.
func parseLogcat(_ raw: String) -> LogLine? {
    var raw = raw
    return raw.withUTF8 { text in
        var at = 0
        func isSpace(_ byte: UInt8) -> Bool { byte == UInt8(ascii: " ") || byte == UInt8(ascii: "\t") }
        func skipSpaces() -> Bool {
            let from = at
            while at < text.count, isSpace(text[at]) { at += 1 }
            return at > from
        }
        /// At most 15 digits, which no number here comes near and an `Int` holds a thousand times over.
        func number() -> (value: Int, digits: Int)? {
            let from = at
            var value = 0
            while at < text.count, case let digit = Int(text[at]) - 48, (0...9).contains(digit) {
                guard at - from < 15 else { return nil }
                value = value * 10 + digit
                at += 1
            }
            return at > from ? (value, at - from) : nil
        }
        _ = skipSpaces()
        guard let seconds = number(), at < text.count, text[at] == UInt8(ascii: ".") else { return nil }
        at += 1
        guard let millis = number(), millis.digits == 3, skipSpaces(), let pid = number(), skipSpaces(), number() != nil, skipSpaces(),
            at < text.count, let level = LogLine.Level(rawValue: String(UnicodeScalar(text[at])))
        else { return nil }
        at += 1
        guard skipSpaces() else { return nil }
        // The tag is padded, and ends at the first ": ".
        guard let colon = (at..<text.count).first(where: { text[$0] == UInt8(ascii: ":") && $0 + 1 < text.count && text[$0 + 1] == UInt8(ascii: " ") })
        else { return nil }
        var end = colon
        while end > at, isSpace(text[end - 1]) { end -= 1 }
        return LogLine(
            t: seconds.value * 1000 + millis.value, level: level, tag: String(decoding: text[at..<end], as: UTF8.self), pid: pid.value,
            msg: String(decoding: text[(colon + 2)...], as: UTF8.self))
    }
}

/// The device's log, its last lines first, until what is returned is called.
func logcat(_ adb: String, _ serial: String, line: @escaping (LogLine) -> Void) -> (@Sendable () -> Void)? {
    guard let child = try? Child([adb, "-s", serial, "logcat", "-v", "epoch", "-T", String(logHistory)], output: .pipe) else { return nil }
    var lines = Lines()
    child.stream { piece in
        lines.push(piece) { if let parsed = parseLogcat($0) { line(parsed) } }
    }
    return { child.signal(SIGKILL) }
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
    var isTablet = false
}

/// By the model's id in Google's list, as "pixel_tablet".
private func isTablet(_ model: String) -> Bool { model.contains("tablet") || model == "pixel_c" }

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
        abi: values["abi.type"].flatMap { $0.isEmpty ? nil : $0.cut(to: 32) }, postures: postures.isEmpty ? nil : postures,
        isTablet: isTablet(values["hw.device.name"] ?? ""))
}

/// hw.ramSize from config.ini ("2048", "2048M" or "2G"), in bytes.
func parseRamSize(_ text: String) -> Int? {
    guard let m = text.firstMatch(of: #/(?im)^hw\.ramSize[ \t]*=[ \t]*(\d+)[ \t]*([MG]?)B?[ \t]*\r?$/#), let n = Int(m.1)
    else { return nil }
    return n * 1024 * 1024 * (m.2.uppercased() == "G" ? 1024 : 1)
}

/// The emulator raises an AVD's memory to this whatever its config says, by its screen and not by its Android version
/// (measured on 37.3.10: 2.5 GB up to 1080x2424, 4 GB from 1280x2856).
private func leastRAM(isLarge: Bool) -> Int { (isLarge ? 4096 : 2560) * 1024 * 1024 }

/// The memory an emulator with this config.ini really gets.
func emulatorRAM(_ text: String) -> Int? {
    let values = ini(text)
    guard let configured = parseRamSize(text) else { return nil }
    guard let width = values["hw.lcd.width"].flatMap({ Int($0) }), let height = values["hw.lcd.height"].flatMap({ Int($0) }),
        (1...10_000).contains(width), (1...10_000).contains(height)
    else { return configured }
    return max(configured, leastRAM(isLarge: width * height > 3_000_000))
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

// MARK: Making one

/// Google's own tool for AVDs. It is a Java program, and asks a question that "no" answers.
private func avdmanager(_ arguments: [String], home: String, sdk: String, java: String) -> Output {
    var env = ProcessInfo.processInfo.environment
    (env["HOME"], env["ANDROID_AVD_HOME"], env["ANDROID_HOME"], env["ANDROID_SDK_ROOT"]) = (home, "\(home)/.android/avd", sdk, sdk)
    if !java.isEmpty { env["JAVA_HOME"] = java }
    // Each argument stays one word: "$@" is not read by the shell again.
    return Child.run(
        ["/bin/sh", "-c", #"echo no | "$0" "$@""#, "\(sdk)/cmdline-tools/latest/bin/avdmanager"] + arguments, env: env, timeout: 90)
}

/// `avdmanager list device`: phones, foldables and tablets, the ones most likely wanted first. Watches, TVs, cars
/// and the old generic sizes are left out. Nil when the tool said nothing useful.
func avdModels(_ said: Output) -> [Model]? {
    let found = said.text.matches(of: #/id: \d+ or "([a-z0-9_]+)"\s+Name: ([^\n]+)/#).compactMap { m -> Model? in
        let id = String(m.1)
        guard matches(id, #/pixel(_[a-z0-9_]+)?|(small|medium)_(phone|tablet)/#) else { return nil }
        let family: Model.Family = id.contains("fold") ? .foldable : isTablet(id) ? .tablet : .phone
        return Model(id: id, name: m.2.trimmingCharacters(in: .whitespaces).cut(to: 64), platform: .android, family: family, systems: [],
            // Google's list says no screen size; this holds for all of its 38 models.
            memBytes: footprint(leastRAM(isLarge: id.contains(#/fold|_pro|[^a]_xl|pixel_xl|pixel_tablet|medium_tablet|pixel_c$/#))))
    }
    func generation(_ id: String) -> Int { id.firstMatch(of: #/^pixel_(\d+)/#).flatMap { Int($0.1) } ?? 0 }
    let newest = found.map { generation($0.id) }.max() ?? 0
    func rank(_ id: String) -> Int {
        switch id {
        case _ where generation(id) == newest && newest > 0: 0
        case "pixel_\(newest - 1)": 1
        case "pixel_\(newest - 2)": 2
        case "pixel_tablet": 3
        case "small_phone": 4
        default: 100 - generation(id)
        }
    }
    let sorted = found.enumerated().sorted { (rank($0.element.id), $0.offset) < (rank($1.element.id), $1.offset) }.map(\.element)
    return sorted.isEmpty ? nil : sorted
}

/// An AVD name for a device's name: "Pixel 10 Pro" is Pixel_10_Pro, a second one Pixel_10_Pro_2. No dash, so it never
/// looks like a phone's or a simulator's id.
func freeAvdName(_ name: String, isTaken: (String) -> Bool) -> String {
    let words = name.replacing(#/[^A-Za-z0-9]+/#, with: "_").trimmingCharacters(in: CharacterSet(charactersIn: "_"))
    let base = words.isEmpty ? "Device" : String(words.prefix(48))
    return ([base] + (2...).lazy.prefix(200).map { "\(base)_\($0)" }).first { !isTaken($0) } ?? "\(base)_\(UUID().uuidString.prefix(8))"
}

/// A fresh config.ini made to run the image at `path`, with the name a person gave the device.
func pointed(_ text: String, at path: String, _ system: String, named name: String) -> String {
    let new = [
        "image.sysdir.1": "\(path)/", "target": system, "avd.ini.displayname": name,
    ]
    let kept = text.split(separator: "\n").filter { line in
        line.split(separator: "=").first.map { new[$0.trimmingCharacters(in: .whitespaces)] == nil } ?? true
    }
    return (kept.map(String.init) + new.sorted { $0.key < $1.key }.map { "\($0.key)=\($0.value)" }).joined(separator: "\n") + "\n"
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
        // Its id is what the SDK calls it. The name is for people: "Pixel 8a" for Pixel_8a.
        let avd = values["avd.id"] ?? values["avd.name"]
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

/// AVDs that run without a token for us, as Android Studio starts them: they are used there, and left alone here.
func emulatorsElsewhere(_ home: String) -> Set<String> {
    let folder = "\(home)/Library/Caches/TemporaryItems/avd/running"
    let files = (try? FileManager.default.contentsOfDirectory(atPath: folder)) ?? []
    return files.reduce(into: []) { found, file in
        guard let m = file.wholeMatch(of: #/pid_(\d+)\.ini/#), let pid = pid_t(m.1), kill(pid, 0) == 0 || errno == EPERM,
            let text = try? String(contentsOfFile: "\(folder)/\(file)", encoding: .utf8), parseDiscovery(text) == nil
        else { return }
        let values = ini(text)
        found.formUnion([values["avd.name"], values["avd.id"]].compactMap(\.self))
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
                configuredBytes: emulatorRAM(config(home, a.avd)), expectedBytes: key(a.avd).flatMap { notes[$0] })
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
            let added = withKeyboard(config(home, avd)).map {
                (try? $0.write(toFile: configPath(home, avd), atomically: true, encoding: .utf8)) != nil
            } ?? false
            // A group of its own and nothing of ours open: the emulator outlives a mobilerigd restart.
            return (try? Child(["\(sdk)/emulator/emulator"] + arguments, env: env)).map { ($0, added) }
        }
        guard let (child, addedKeyboard) = started else {
            release(avd)
            return .fail("The rig could not start its emulator. Press Check again on the rig.")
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
        let text = config(home, avd)
        let ready = pointed(text, at: image, new.system, named: new.name)
        // Google's tools read the version here, beside the folder.
        let beside = "\(avds)/\(avd).ini"
        if let said = try? String(contentsOfFile: beside, encoding: .utf8) {
            try? said.replacing(#/(?m)^target=.*$/#, with: "target=\(new.system)").write(toFile: beside, atomically: true, encoding: .utf8)
        }
        guard made.ok, !text.isEmpty, (try? ready.write(toFile: configPath(home, avd), atomically: true, encoding: .utf8)) != nil else {
            remove(avd)
            return .fail("The rig's Android tools could not make \(new.name). Press Check again on the rig.")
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
            let text = config(home, String(name.dropLast(4)))
            guard text.contains("image.sysdir.1") else { return nil }
            if let id = images.brought(text) { used.insert(id) }
        }
        return used
    }

    /// The version mobilerigd downloaded for this AVD, when no other AVD runs it.
    private func onlyUser(_ avd: String) -> String? {
        guard let id = images.brought(config(home, avd)), let others = used(without: avd) else { return nil }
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
