// A simulator's log, read with its own `log`: what it logged before, then what it logs now.
import Darwin
import Foundation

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
