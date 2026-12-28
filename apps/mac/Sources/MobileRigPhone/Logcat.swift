import Foundation
import MobileRigSetup
import MobileRigStream
import Synchronization

/// The phone's log, read by this Mac's adb.
enum Logcat {
    /// The last lines a window gets when it opens, as many as from the rig.
    static let history = 500

    /// One line of `adb logcat -v epoch`; nil for headers.
    static func parse(_ line: Substring) -> LogLine? {
        guard let m = line.wholeMatch(of: /\s*(\d+)\.(\d{3})\s+(\d+)\s+\d+\s+([VDIWEF])\s+(.*?)\s*: (.*)/),
            let seconds = Double(m.1), let millis = Double(m.2), let pid = Int(m.3), let level = LogLine.Level(rawValue: String(m.4))
        else { return nil }
        return LogLine(t: seconds * 1000 + millis, level: level, tag: String(m.5.prefix(128)), pid: pid, msg: String(m.6.prefix(4096)))
    }

    static func follow(adb: String, serial: String, last: Int, into: AsyncStream<LogEvent>.Continuation) async {
        let rest = Mutex("")
        _ = try? await Shell.run(adb, ["-s", serial, "logcat", "-v", "epoch", "-T", "\(last)"], keep: 0) { piece in
            let lines = rest.withLock { rest in
                // By scalar: as characters, "\r\n" is one and would not split.
                var parts = (rest + piece).unicodeScalars.split(separator: "\n", omittingEmptySubsequences: false)
                rest = String(String.UnicodeScalarView(parts.removeLast().prefix(8192)))
                return parts.compactMap { line in
                    parse(Substring(line.last == "\r" ? line.dropLast() : line))
                }
            }
            if !lines.isEmpty { into.yield(.lines(lines)) }
        }
    }
}
