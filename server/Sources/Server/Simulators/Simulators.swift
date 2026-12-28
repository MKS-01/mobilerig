// iOS simulators on this rig, in the device set of the user mobilerigd runs as (_mobilerig). They are listed and
// driven with simctl; the screen and input come from `mobilerigd sim`, a child of its own.
import Darwin
import Foundation

struct Simulator: Equatable {
    /// CoreSimulator's own id; only simctl and the mirror see it.
    var udid: String
    /// The name on the wire, e.g. "ios-iphone-17e-27.0".
    var id: String
    var name: String
    var os: String
    var state: Device.State
    var isTablet = false
    var folds = false
}

/// The one iPhone with a hinge so far. simctl does not say which do.
private func isFoldable(_ type: String) -> Bool { type.hasSuffix(".iPhone-Duo") }

/// `simctl list devices -j`: usable iOS simulators, iPhones first. Watches and TVs are left out.
func parseSimulators(_ data: Data) -> [Simulator]? {
    guard let root = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else { return nil }
    let byRuntime = root["devices"] as? [String: Any] ?? [:]
    let states: [String: Device.State] = ["Shutdown": .off, "Booting": .booting, "Booted": .running, "Shutting Down": .stopping]
    var out: [Simulator] = []
    var used: Set<String> = []
    for runtime in byRuntime.keys.sorted(by: { $0.localizedStandardCompare($1) == .orderedAscending }) {
        guard let version = runtime.firstMatch(of: #/\.iOS-(\d+(?:-\d+)*)$/#).map({ $0.1.replacingOccurrences(of: "-", with: ".") }),
            let list = byRuntime[runtime] as? [[String: Any]]
        else { continue }
        for d in list {
            let udid = d["udid"] as? String ?? ""
            guard d["isAvailable"] as? Bool == true, matches(udid, #/[0-9A-F]{8}(-[0-9A-F]{4}){3}-[0-9A-F]{12}/#) else { continue }
            let name = (d["name"] as? String ?? "Simulator").cut(to: 64)
            let slug = String(
                name.lowercased().replacing(#/[^a-z0-9]+/#, with: "-").trimmingCharacters(in: CharacterSet(charactersIn: "-"))
                    .prefix(36))
            var id = "ios-\(slug.isEmpty ? "simulator" : slug)-\(version)"
            // Two simulators may share a name; the second says which one it is.
            if used.contains(id) { id += "-\(udid.prefix(4).lowercased())" }
            used.insert(id)
            out.append(Simulator(udid: udid, id: id, name: name, os: "iOS \(version)", state: states[d["state"] as? String ?? ""] ?? .off,
                    isTablet: (d["deviceTypeIdentifier"] as? String ?? name).contains("iPad"),
                    folds: isFoldable(d["deviceTypeIdentifier"] as? String ?? "")))
        }
    }
    return out.filter { !$0.isTablet } + out.filter(\.isTablet)
}

/// `simctl list devicetypes runtimes -j`: the iPhones and iPads each installed iOS can run, newest first as Apple lists
/// them. Those that differ only in memory come last.
func parseSimulatorCatalog(_ data: Data) -> Catalog? {
    guard let root = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any], let runtimes = root["runtimes"] as? [[String: Any]]
    else { return nil }
    var out = Catalog()
    for runtime in runtimes.sorted(by: { ($0["version"] as? String ?? "").localizedStandardCompare($1["version"] as? String ?? "") == .orderedDescending }) {
        guard runtime["isAvailable"] as? Bool == true, runtime["platform"] as? String == "iOS",
            let id = runtime["identifier"] as? String, matches(id, #/[A-Za-z0-9.\-]{1,128}/#), let version = runtime["version"] as? String
        else { continue }
        out.systems.append(
            System(id: id, name: "iOS \(version.cut(to: 16))", platform: .ios, diskBytes: 3_000_000_000))
        for type in runtime["supportedDeviceTypes"] as? [[String: Any]] ?? [] {
            guard let model = type["identifier"] as? String, matches(model, #/[A-Za-z0-9.\-]{1,128}/#), let name = type["name"] as? String,
                let family = type["productFamily"] as? String, ["iPhone", "iPad"].contains(family)
            else { continue }
            if let at = out.models.firstIndex(where: { $0.id == model }) {
                out.models[at].systems.append(id)
            } else {
                out.models.append(
                    Model(id: model, name: name.cut(to: 64), platform: .ios, family: family == "iPad" ? .tablet : isFoldable(model) ? .foldable : .phone, systems: [id],
                        memBytes: lightBytes))
            }
        }
    }
    let rare: (Model) -> Bool = { $0.name.hasSuffix("GB)") }
    out.models = out.models.filter { !rare($0) } + out.models.filter(rare)
    return out
}

private func isBundle(_ text: String) -> Bool { Name.isPackage(text) }

/// The simctl arguments for one app action, or nil if the bundle id is not one. `clear` has none.
func simulatorAppArguments(_ action: AppAction, _ udid: String, _ bundle: String) -> [String]? {
    let verb: [AppAction: String] = [.launch: "launch", .stop: "terminate", .uninstall: "uninstall"]
    guard let word = verb[action], isBundle(bundle) else { return nil }
    return [word, udid, bundle]
}

func simulatorURLArguments(_ udid: String, _ url: String) -> [String]? {
    // file: is left out: a simulator shares the rig's file system.
    Name.isURL(url) && !url.lowercased().hasPrefix("file:") ? ["openurl", udid, url] : nil
}

// MARK: Keys and touches

// USB HID keyboard usages (page 7) on a US layout, which is what a simulator expects.
private let namedKeys = [
    "Enter": 40, "Escape": 41, "Backspace": 42, "Tab": 43, "Home": 74, "PageUp": 75, "Delete": 76, "End": 77,
    "PageDown": 78, "ArrowRight": 79, "ArrowLeft": 80, "ArrowDown": 81, "ArrowUp": 82,
]
// From usage 30 up: the plain and the shifted character of each key. 40 to 43 are named keys.
private let row = Array("1234567890\0\0\0\0 -=[]\\\0;'`,./")
private let shifted = Array("!@#$%^&*()\0\0\0\0\0_+{}|\0:\"~<>?")

/// A web key name as a usage and shift, or nil when a simulator has no such key.
func hidKey(_ key: String) -> (usage: Int, shift: Bool)? {
    if let usage = namedKeys[key] { return (usage, false) }
    guard key.unicodeScalars.count == 1, let character = key.first, character != "\0" else { return nil }
    if let ascii = character.lowercased().first?.asciiValue, (97...122).contains(ascii) {
        return (4 + Int(ascii) - 97, character.isUppercase)
    }
    if let at = row.firstIndex(of: character) { return (30 + at, false) }
    return shifted.firstIndex(of: character).map { (30 + $0, true) }
}

/// Touches and keys as the mirror's one-line commands.
struct SimulatorInput {
    private var down = false

    mutating func touch(id: Int, x: Double, y: Double, pressed: Bool) -> String? {
        // One finger: the mirror has one pointer.
        guard id == 0, pressed || down else { return nil }
        let phase = pressed ? (down ? "m" : "d") : "u"
        down = pressed
        return "t \(phase) \(String(format: "%.5f %.5f", x, y))"
    }

    static func key(_ key: String) -> String? {
        if key == "GoHome" { return "h" }
        if key == "AppSwitch" { return "s" }
        return hidKey(key).map { "k \($0.usage) \($0.shift ? 1 : 0)" }
    }
}

// MARK: Logs

/// iOS logs hundreds of lines a second, and its frameworks log inside every app too, which would bury
/// the app being tested: installed apps only, with Apple's own lines only when they are errors.
let logPredicate =
    #"processImagePath CONTAINS "/Containers/Bundle/Application/" AND (NOT subsystem BEGINSWITH "com.apple." OR messageType == error OR messageType == fault)"#

/// One `log stream --style ndjson` line; nil for its header and anything malformed.
func parseSimulatorLog(_ raw: String) -> LogLine? {
    let levels: [String: LogLine.Level] = ["Debug": .D, "Info": .I, "Default": .I, "Error": .E, "Fault": .F]
    guard raw.hasPrefix("{"), let j = (try? JSONSerialization.jsonObject(with: Data(raw.utf8))) as? [String: Any],
        let level = levels[j["messageType"] as? String ?? ""], let message = j["eventMessage"] as? String,
        // "2026-12-18 23:37:46.717810+0530"
        let m = (j["timestamp"] as? String)?.wholeMatch(
            of: #/(\d{4})-(\d\d)-(\d\d) (\d\d):(\d\d):(\d\d)\.(\d{3})\d*([+-])(\d\d)(\d\d)/#)
    else { return nil }
    var time = tm()
    (time.tm_year, time.tm_mon, time.tm_mday) = (Int32(m.1)! - 1900, Int32(m.2)! - 1, Int32(m.3)!)
    (time.tm_hour, time.tm_min, time.tm_sec) = (Int32(m.4)!, Int32(m.5)!, Int32(m.6)!)
    let offset = (Int(m.9)! * 3600 + Int(m.10)! * 60) * (m.8 == "-" ? -1 : 1)
    let process = (j["processImagePath"] as? String ?? "").split(separator: "/").last.map(String.init)
    let category = j["category"] as? String ?? ""
    return LogLine(
        t: (timegm(&time) - offset) * 1000 + Int(m.7)!, level: level,
        tag: !category.isEmpty ? category : process ?? "app",
        pid: max(0, (j["processID"] as? NSNumber)?.intValue ?? 0), msg: message)
}

/// A simulator's log, its last minutes first, until what is returned is called.
func simulatorLog(
    _ simctl: String, _ environment: [String: String], _ udid: String, only predicate: String = logPredicate,
    line: @escaping @Sendable (LogLine) -> Void
) -> (@Sendable () -> Void)? {
    let command = [simctl, "spawn", udid, "log"], shape = ["--style", "ndjson", "--predicate", predicate]
    guard let live = try? Child(command + ["stream", "--level", "debug"] + shape, env: environment, output: .pipe) else { return nil }
    let before = Held<Child>(ifLate: { $0.stop() }), order = LogOrder(line)
    @Sendable func readBefore() {
        guard let child = try? Child(command + ["show", "--last", "5m", "--info", "--debug"] + shape, env: environment, output: .pipe)
        else { return order.start() }
        before.set(child)
        read(child, into: order.before) { order.start() }
        // One that hangs must not hold back what is logged now.
        DispatchQueue.global().asyncAfter(deadline: .now() + 10) {
            child.stop()
            order.start()
        }
    }
    // `log stream` says so once it listens. Only then, or a line between the two would be in neither.
    var isListening = false
    read(live, into: order.now) {} heard: {
        if !isListening { readBefore() }
        isListening = true
    }
    return {
        live.stop()
        before.end()?.stop()
    }
}

private func read(_ child: Child, into line: @escaping (LogLine) -> Void, end: @escaping () -> Void, heard: @escaping () -> Void = {}) {
    // A JSON line cut in half would be dropped, so allow long ones.
    var lines = Lines(longest: 1024 * 1024)
    child.stream({ piece in
        heard()
        lines.push(piece) { if let parsed = parseSimulatorLog($0) { line(parsed) } }
    }, end: end)
}

/// Puts what a simulator logged before in front of what it logs now, with nothing twice.
final class LogOrder: @unchecked Sendable {
    private let line: (LogLine) -> Void
    private let lock = NSLock()
    private var old: [LogLine] = []
    /// What came meanwhile; nil once lines go straight through.
    private var waiting: [LogLine]? = []

    init(_ line: @escaping (LogLine) -> Void) { self.line = line }

    /// Too late once new lines go through.
    func before(_ one: LogLine) { lock.withLock { if waiting != nil { Self.keep(one, in: &old) } } }

    func now(_ one: LogLine) {
        lock.withLock {
            if waiting == nil { line(one) } else { Self.keep(one, in: &waiting!) }
        }
    }

    func start() {
        lock.withLock {
            guard let new = waiting else { return }
            let known = Set(old)
            for one in old.suffix(logHistory) + new.filter({ !known.contains($0) }) { line(one) }
            (old, waiting) = ([], nil)
        }
    }

    private static func keep(_ one: LogLine, in lines: inout [LogLine]) {
        lines.append(one)
        if lines.count >= 2 * logHistory { lines.removeFirst(lines.count - logHistory) }
    }
}

// MARK: Installing

/// Limits on what an uploaded archive may unpack to.
struct AppLimits {
    var bytes = 2 * 1024 * 1024 * 1024
    var entries = 50_000
}

enum Unpacked {
    /// The .app, and the folder to remove once it is installed.
    case app(String, folder: String)
    case refused(String)
}

private func realPath(_ path: String) -> String? {
    guard let resolved = realpath(path, nil) else { return nil }
    defer { free(resolved) }
    return String(cString: resolved)
}

/// The .app folders under `folder`, or nil if any link in it leads out (or nowhere).
private func findApps(_ folder: String) -> [String]? {
    guard let root = realPath(folder).map({ $0 + "/" }) else { return nil }
    var apps: [String] = []
    // Walked by hand: an enumerator that follows links would follow the very ones being checked.
    func walk(_ at: String, inApp: Bool) -> Bool {
        guard let names = try? FileManager.default.contentsOfDirectory(atPath: at) else { return false }
        return names.allSatisfy { name in
            let path = "\(at)/\(name)"
            var info = stat()
            guard lstat(path, &info) == 0 else { return false }
            if info.st_mode & S_IFMT == S_IFLNK {
                // The real path, not the text of the link: links can be chained to mislead.
                return realPath(path).map { ($0 + "/").hasPrefix(root) } ?? false
            }
            guard info.st_mode & S_IFMT == S_IFDIR else { return true }
            let isApp = !inApp && name.lowercased().hasSuffix(".app")
            if isApp { apps.append(path) }
            return walk(path, inApp: inApp || isApp)
        }
    }
    return walk(folder, inApp: false) ? apps : nil
}

/// Unpacks a zipped simulator .app beside the upload and checks it before simctl sees it: sizes
/// first, then no link that leaves the folder, then that it is built for a simulator.
func unpackApp(_ zip: String, limits: AppLimits = AppLimits()) -> Unpacked {
    let listed = Child.run(["/usr/bin/zipinfo", "-t", zip])
    guard let m = listed.text.firstMatch(of: #/(\d+) files?, (\d+) bytes uncompressed/#), let count = Int(m.1), let bytes = Int(m.2)
    else { return .refused("That zip could not be read.") }
    guard count <= limits.entries, bytes <= limits.bytes else { return .refused("That zip unpacks to more than the rig allows.") }

    var template = Array("\((zip as NSString).deletingLastPathComponent)/app-XXXXXX".utf8CString)
    guard let made = mkdtemp(&template) else { return .refused("That zip could not be read.") }
    let folder = String(cString: made)
    func no(_ text: String) -> Unpacked {
        try? FileManager.default.removeItem(atPath: folder)
        return .refused(text)
    }
    // bsdtar refuses "..", absolute paths and writing through links unless told otherwise. The headers
    // can lie about sizes, so a file past the limit also stops it (512-byte blocks).
    let unpacked = Child.run(
        [
            "/bin/sh", "-c", #"ulimit -f "$1"; exec /usr/bin/bsdtar -xf "$2" -C "$3""#, "sh",
            String((limits.bytes + 511) / 512), zip, folder,
        ], timeout: 120)
    guard unpacked.ok else { return no("That zip could not be unpacked.") }
    guard let apps = findApps(folder) else { return no("That app links to files outside itself.") }
    guard apps.count == 1, let app = apps.first else { return no("The zip must hold exactly one .app.") }
    let plist = "\(app)/Info.plist"
    var isFolder: ObjCBool = false
    guard FileManager.default.fileExists(atPath: plist, isDirectory: &isFolder), !isFolder.boolValue else {
        return no("That .app has no Info.plist.")
    }
    let platforms = Child.run(["/usr/bin/plutil", "-extract", "CFBundleSupportedPlatforms", "json", "-o", "-", plist])
    guard platforms.ok, platforms.text.contains("\"iPhoneSimulator\"") else {
        return no("That app is built for a real iPhone. Build it for a simulator (iphonesimulator).")
    }
    return .app(app, folder: folder)
}

/// Why simctl refused an install, without its paths.
func simulatorInstallError(_ text: String) -> String {
    let code = text.firstMatch(of: #/domain=([A-Za-z]+), code=(\d+)/#)
    return "Install failed\(code.map { ": \($0.1) \($0.2)" } ?? ""). Is it built for Apple silicon and this iOS version?"
}

// MARK: A shared read

/// One read shared by its callers, at most one at a time. `simctl` takes 20 s and more while a
/// simulator boots, so once there is an answer a slow read does not hold anyone up: they get it.
final class Shared<Value: Sendable>: @unchecked Sendable {
    private let age: TimeInterval
    private let patience: TimeInterval
    private let read: @Sendable () -> Value?
    private let changed = NSCondition()
    private var last: (value: Value, at: Date)?
    private var reading = false
    private var done = 0

    init(age: TimeInterval, patience: TimeInterval = 1, read: @escaping @Sendable () -> Value?) {
        (self.age, self.patience, self.read) = (age, patience, read)
    }

    /// A read that fails keeps the last answer.
    func get() -> Value? {
        changed.lock()
        defer { changed.unlock() }
        if let last, Date().timeIntervalSince(last.at) <= age { return last.value }
        let wanted = done + 1
        begin()
        let limit = last == nil ? Date.distantFuture : Date() + patience
        while done < wanted {
            if !changed.wait(until: limit) { break }
        }
        return last?.value
    }

    /// A read begun from now on, for a caller that has just changed something.
    func fresh() {
        changed.lock()
        defer { changed.unlock() }
        while reading { changed.wait() }
        let wanted = done + 1
        begin()
        while done < wanted { changed.wait() }
    }

    func drop() {
        changed.lock()
        last?.at = .distantPast
        changed.unlock()
    }

    /// With the lock held.
    private func begin() {
        guard !reading else { return }
        reading = true
        Thread.detachNewThread { [self] in
            let value = read()
            changed.lock()
            if let value { last = (value, Date()) }
            reading = false
            done += 1
            changed.broadcast()
            changed.unlock()
        }
    }
}

// MARK: The manager

public final class SimulatorDevices: DeviceManager, @unchecked Sendable {
    private let developerDir: String
    private let mirror: String
    private let box: Int
    private let bootTimeout: TimeInterval
    private let simctl: String
    private let environment: [String: String]
    private let listed: Shared<[Simulator]>
    private let offered: Shared<Catalog>
    private let changing: ChangeLock
    private let notes: SimulatorNotes
    private let lock = NSLock()
    private var transient: [String: Device.State] = [:]
    /// Counts each simulator's boots and stops: a boot still waiting after a stop must not touch the next one.
    private var turns: [String: Int] = [:]
    /// Each simulator's CPU time at the last reading.
    private var before: [String: (cpuMs: Int, at: Date)] = [:]

    private struct Usage: Sendable {
        var memBytes: Int
        var cpuPct: Int?
        var upS: Int
    }
    private var measured: Shared<[String: Usage]>!

    /// `developerDir` is Xcode's Contents/Developer: without one the rig simply has no simulators.
    /// `mirror` is mobilerigd itself. `notes` is the file that keeps what each simulator took.
    public init(developerDir: String, mirror: String, box: Int, notes: String? = nil, bootTimeout: TimeInterval = 180) {
        self.notes = SimulatorNotes(path: notes)
        (self.developerDir, self.mirror, self.box, self.bootTimeout) = (developerDir, mirror, box, bootTimeout)
        let simctl = "\(developerDir)/usr/bin/simctl"
        var environment = ProcessInfo.processInfo.environment
        environment["DEVELOPER_DIR"] = developerDir
        (self.simctl, self.environment) = (simctl, environment)
        listed = Shared(age: readingSeconds) { [environment] in
            guard FileManager.default.isExecutableFile(atPath: simctl) else { return [] }
            let r = Child.run([simctl, "list", "devices", "-j"], env: environment, timeout: 30)
            // A failure keeps the last list: a slow rig must not look like one with no simulators.
            return r.ok ? parseSimulators(r.out) : nil
        }
        offered = Shared(age: 60) { [environment] in
            guard FileManager.default.isExecutableFile(atPath: simctl) else { return Catalog() }
            let r = Child.run([simctl, "list", "devicetypes", "runtimes", "-j"], env: environment, timeout: 30)
            return r.ok ? parseSimulatorCatalog(r.out) : nil
        }
        changing = ChangeLock(path: (notes ?? NSTemporaryDirectory() + "mobilerig-simulators") + ".lock")
        // Waited for, as for emulators: the memory limit counts on it.
        measured = Shared(age: readingSeconds, patience: 60) { [weak self] in self?.measure() }
    }

    private func sim(_ arguments: [String], timeout: TimeInterval = 60) -> Output {
        Child.run([simctl] + arguments, env: environment, timeout: timeout)
    }

    private var simulators: [Simulator] { listed.get() ?? [] }
    private func find(_ id: String) -> Simulator? { simulators.first { $0.id == id } }
    private func state(_ s: Simulator) -> Device.State { lock.withLock { transient[s.id] } ?? s.state }

    private func measure() -> [String: Usage] {
        let live = simulators.filter { $0.state != .off }
        guard !live.isEmpty else { return [:] }
        let rows = simulatorUsage(live.map(\.udid))
        let now = Date()
        return lock.withLock {
            var next: [String: (cpuMs: Int, at: Date)] = [:]
            var out: [String: Usage] = [:]
            for u in rows {
                // CPU is what was used since the last reading; processes that ended take theirs along.
                let pct = before[u.udid].map {
                    max(0, Int((Double(u.cpuMs - $0.cpuMs) / max(1, now.timeIntervalSince($0.at) * 1000) * 100).rounded()))
                }
                next[u.udid] = (u.cpuMs, now)
                out[u.udid] = Usage(memBytes: u.memBytes, cpuPct: pct, upS: u.upS)
            }
            before = next
            return out
        }
    }

    public func list() -> [Device] {
        simulators.map { s in
            Device(avd: s.id, name: s.name, platform: .ios, abi: "arm64", state: state(s), kind: .simulator, os: s.os,
                postures: s.folds ? [.closed, .half, .open] : nil, tablet: s.isTablet ? true : nil)
        }
    }

    public func memory() -> [DeviceMemory] {
        let use = measured.get() ?? [:]
        return simulators.map { s in
            let now = state(s)
            let settled = now == .running ? use[s.udid].flatMap { $0.upS >= settleSeconds ? $0 : nil } : nil
            if let settled { notes.measured(s.udid, settled.memBytes) }
            let note = notes[s.udid]
            // One that is off boots light next, however it last ran.
            return DeviceMemory(
                avd: s.id, name: s.name, running: now != .off, usedBytes: settled?.memBytes,
                expectedBytes: now == .off ? note.light ?? lightBytes : note.expected, wholeBytes: note.whole ?? wholeBytes)
        }
    }

    public func workloads() -> [Workload] {
        let use = measured.get() ?? [:]
        return simulators.compactMap { s in
            use[s.udid].map {
                Workload(
                    id: s.id, name: s.name, kind: .simulator, state: .running, memBytes: $0.memBytes,
                    cpuPct: $0.cpuPct.map { min(6400, $0) }, upS: $0.upS)
            }
        }
    }

    /// With the lock held: `state` until this turn settles.
    private func begin(_ id: String, _ state: Device.State) -> Int {
        transient[id] = state
        turns[id, default: 0] += 1
        return turns[id]!
    }

    private func isCurrent(_ id: String, _ turn: Int) -> Bool { lock.withLock { turns[id] == turn } }

    /// Holds the turn's transient state while `work` runs.
    private func settle(_ id: String, _ turn: Int, _ work: @escaping @Sendable () -> Void) {
        Thread.detachNewThread { [self] in
            work()
            // Only a list read after it ended may take over, or a booted one would show as off.
            listed.fresh()
            lock.withLock { if turns[id] == turn { transient[id] = nil } }
        }
    }

    public func boot(_ id: String, whole: Bool) -> ActionResult {
        guard let s = find(id) else { return .fail("No device named \(id) on this rig.") }
        let claimed = lock.withLock { (transient[id] ?? s.state) == .off ? begin(id, .booting) : nil }
        guard let turn = claimed else { return .fail("\(s.name) is already running.") }
        // Before it boots, so the memory limit counts it right from the start.
        notes.booted(s.udid, whole ? .whole : .unknown)
        guard sim(["boot", s.udid]).ok else {
            _ = lock.withLock { transient.removeValue(forKey: id) }
            listed.drop()
            return .fail("\(s.name) did not start. Check that Xcode on the rig is set up.")
        }
        settle(id, turn) { [self] in
            // Killed at the limit: a half-booted simulator would hold its memory for nothing.
            let isUp = sim(["bootstatus", s.udid], timeout: bootTimeout).ok
            guard isCurrent(id, turn) else { return }
            guard isUp else {
                _ = sim(["shutdown", s.udid])
                return
            }
            guard !whole else { return }
            let root = sim(["getenv", s.udid, "SIMULATOR_ROOT"]).text.trimmingCharacters(in: .whitespacesAndNewlines)
            // If it fails the simulator is only heavier, and stays counted as one with all of iOS.
            guard let stop = stopUnneeded(root: root), isCurrent(id, turn) else { return }
            // 113: one of them was not loaded, and the others are stopped all the same.
            if [0, 113].contains(sim(["spawn", s.udid] + stop).code), isCurrent(id, turn) { notes.booted(s.udid, .light) }
        }
        return .done("Booting \(s.name).")
    }

    public func stop(_ id: String) -> ActionResult {
        let found = find(id)
        // One that is still booting holds its memory already, so it can be stopped too.
        guard let s = found, [.running, .booting].contains(state(s)) else {
            return .fail("\(found?.name ?? id) is not running.")
        }
        let turn = lock.withLock { begin(id, .stopping) }
        settle(id, turn) { [self] in _ = sim(["shutdown", s.udid]) }
        return .done("Stopping \(s.name).")
    }

    // MARK: Adding and deleting

    public func catalog() -> Catalog {
        var out = offered.get() ?? Catalog()
        out.freeBytes = freeDisk(NSHomeDirectory())
        return out
    }

    public func create(_ new: NewDevice, _ making: Making) -> ActionResult {
        let offer = catalog()
        guard let model = offer.models.first(where: { $0.id == new.model }), model.systems.contains(new.system),
            let system = offer.systems.first(where: { $0.id == new.system })
        else { return .fail("This rig can't make that device.") }
        guard offer.freeBytes >= system.diskBytes else {
            return .fail("\(new.name) needs about \(gigabytes(system.diskBytes)) and the rig has \(gigabytes(offer.freeBytes)) free.")
        }
        return changing.hold {
            listed.fresh()
            // Names, not only ids: two of the same can't be told apart in a list.
            guard !simulators.contains(where: { $0.name.caseInsensitiveCompare(new.name) == .orderedSame }) else {
                return .fail("There is already a device called \(new.name). Give this one another name.")
            }
            if making.isCanceled { return .fail("Canceled.") }
            let made = sim(["create", new.name, new.model, new.system])
            listed.fresh()
            return made.ok ? .done("Created \(new.name).") : .fail("Xcode on the rig could not make \(new.name).")
        }
    }

    public func belongings(_ id: String) -> Belongings? {
        find(id).map { s in
            Belongings(bytes: diskUse("\(NSHomeDirectory())/Library/Developer/CoreSimulator/Devices/\(s.udid)"), key: identityKey(s.udid))
        }
    }

    public func delete(_ id: String, key: String) -> ActionResult {
        changing.hold {
            listed.fresh()
            // By its key, not its id: once one of two namesakes is gone, the other takes its id.
            guard let s = find(id), identityKey(s.udid) == key else {
                return .fail("That device has changed. Look at it again before you delete it.")
            }
            let turn = lock.withLock { begin(id, .stopping) }
            defer { lock.withLock { if turns[id] == turn { transient[id] = nil } } }
            if s.state != .off { _ = sim(["shutdown", s.udid]) }
            let gone = sim(["delete", s.udid]).ok
            listed.fresh()
            guard gone else { return .fail("\(s.name) could not be deleted.") }
            notes.forget(s.udid)
            return .done("Deleted \(s.name).")
        }
    }

    public func open(_ id: String) throws -> DeviceSession? {
        guard let s = find(id), state(s) == .running else { return nil }
        let child: Child
        do {
            child = try Child(
                [mirror, "sim", s.udid, "--box", String(box), "--developer-dir", developerDir], env: environment,
                input: .pipe, output: .pipe, errors: .pipe)
        } catch {
            throw OpenError("The rig could not start the simulator's screen. Press Check again on the rig.")
        }
        let link = MirrorLink(child)
        let (simctl, environment, udid) = (self.simctl, self.environment, s.udid)
        return DeviceSession(
            start: { link.start(frame: $0, failed: $1) },
            log: { simulatorLog(simctl, environment, udid, line: $0) },
            touch: { link.touch(id: $0, x: $1, y: $2, pressed: $3) },
            key: { if let line = SimulatorInput.key($0) { link.send(line) } },
            actions: SimulatorActions(udid: s.udid, folds: s.folds, simctl: simctl, environment: environment, link: link),
            close: { link.close() },
            tune: { link.send("q \($0.bitrate) \($1 ? 1 : 0) \($0.isHeld ? 1 : 0) \($0.hasRegularKeys ? 1 : 0)") })
    }

    public func install(_ id: String, path: String) -> ActionResult {
        let found = find(id)
        guard let s = found, state(s) == .running else { return .fail("\(found?.name ?? id) is not running. Boot it first.") }
        switch unpackApp(path) {
        case .refused(let why):
            return .fail(why)
        case .app(let app, let folder):
            defer { try? FileManager.default.removeItem(atPath: folder) }
            let r = sim(["install", s.udid, app], timeout: 180)
            return r.ok ? .done("Installed on \(s.name).") : .fail(simulatorInstallError(r.text + r.errorText))
        }
    }
}

/// The pipe to one `mobilerigd sim`. Its commands go in order on a queue of its own.
private final class MirrorLink: @unchecked Sendable {
    private let child: Child
    private let queue = DispatchQueue(label: "mobilerig.sim", qos: .userInteractive)
    private let lock = NSLock()
    private var input = SimulatorInput()
    private var open = true

    init(_ child: Child) { self.child = child }

    func send(_ line: String) {
        queue.async { [self] in
            guard lock.withLock({ open }) else { return }
            try? child.write(Data("\(line)\n".utf8))
        }
    }

    func touch(id: Int, x: Double, y: Double, pressed: Bool) {
        if let line = lock.withLock({ input.touch(id: id, x: x, y: y, pressed: pressed) }) { send(line) }
    }

    func start(frame: @escaping @Sendable (EncodedFrame) -> Void, failed: @escaping @Sendable (String) -> Void) {
        Thread.detachNewThread { [self] in
            var parser = PacketParser()
            var lines = Lines()
            var why = ""
            var broken: String?
            child.pump { isError, bytes in
                if isError {
                    lines.push(bytes) { why = $0 }
                } else if broken == nil {
                    do {
                        for f in try parser.push(bytes) { frame(f) }
                    } catch {
                        broken = (error as? PacketParser.Broken)?.words ?? "the simulator's screen could not be read"
                        child.signalGroup(SIGKILL)
                    }
                }
            }
            lines.flush { why = $0 }
            guard lock.withLock({ open }) else { return }
            let said = why.replacingOccurrences(of: "mobilerig-sim: ", with: "").cut(to: 200)
            failed(broken ?? (said.isEmpty ? "the simulator's screen closed" : said))
        }
    }

    func close() {
        lock.withLock { open = false }
        // The mirror leaves when its input closes; one that hangs is ended.
        queue.async { [child] in child.closeInput() }
        DispatchQueue.global().asyncAfter(deadline: .now() + 2) { [child] in child.signal(SIGKILL) }
    }
}

private struct SimulatorActions: DeviceActions {
    let udid: String
    let folds: Bool
    let simctl: String
    let environment: [String: String]
    let link: MirrorLink

    private func sim(_ arguments: [String]) -> Output { Child.run([simctl] + arguments, env: environment) }

    func rotate(landscape: Bool) -> ActionResult {
        let to = landscape ? "landscape" : "portrait"
        link.send("r \(to)")
        return .done("Turned to \(to). An app that supports only one way up shows sideways.")
    }

    func posture(_ to: Posture) -> ActionResult {
        guard folds else { return .fail("This device does not fold.") }
        link.send("f \(to.rawValue)")
        return .done([Posture.closed: "Folded.", .half: "Half-opened.", .open: "Unfolded."][to]!)
    }

    func openURL(_ url: String) -> ActionResult {
        guard let arguments = simulatorURLArguments(udid, url) else { return .fail("That URL is not allowed.") }
        return sim(arguments).ok ? .done("Opened \(url)") : .fail("No app on this simulator opens that URL.")
    }

    func app(_ action: AppAction, _ bundle: String) -> ActionResult {
        if action == .clear { return .fail("iOS cannot clear one app's data. Uninstall it and install it again.") }
        guard let arguments = simulatorAppArguments(action, udid, bundle) else { return .fail("That bundle id is not allowed.") }
        // simctl reports success for uninstalling an app that was never there.
        guard sim(["get_app_container", udid, bundle]).ok else { return .fail("\(bundle) is not installed on this simulator.") }
        let r = sim(arguments)
        if !r.ok, (r.text + r.errorText).contains("nothing to terminate") { return .fail("\(bundle) is not running.") }
        guard r.ok else { return .fail("iOS refused to \(action.rawValue) \(bundle).") }
        let verb = [AppAction.launch: "Launched", .stop: "Stopped", .uninstall: "Uninstalled"]
        return .done("\(verb[action]!) \(bundle).")
    }
}
