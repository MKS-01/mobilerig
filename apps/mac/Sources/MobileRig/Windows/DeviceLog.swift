import Foundation
import MobileRigStream
import Observation

/// The last lines a device logged, and which of them to show.
@Observable
final class DeviceLog {
    struct Entry: Identifiable, Equatable {
        let id: Int
        let line: LogLine

        /// As it is copied: one line of text, or more when the message has more.
        var text: String { "\(DeviceLog.clock(line.time)) \(line.level.rawValue) \(line.tag): \(line.msg)" }
    }

    /// Cut back by a fifth when full, so the table is not rebuilt for every new line.
    private static let most = 5000

    private(set) var shown: [Entry] = []
    private(set) var count = 0
    /// Lines arrive only while the device's window is open: they come with its stream.
    var isFollowing = false
    var minimum = LogLine.Level.info { didSet { if minimum != oldValue { filter() } } }
    var search = "" { didSet { if search != oldValue { filter() } } }

    @ObservationIgnored private var all: [Entry] = []
    @ObservationIgnored private var nextID = 0

    func add(_ lines: [LogLine]) {
        guard !lines.isEmpty else { return }
        let new = lines.enumerated().map { Entry(id: nextID + $0.offset, line: $0.element) }
        nextID += new.count
        all += new
        if all.count > Self.most {
            all.removeFirst(all.count - Self.most * 4 / 5)
            filter()
        } else {
            let fits = new.filter(matches)
            if !fits.isEmpty { shown += fits }
        }
        count = all.count
    }

    func clear() {
        all = []
        shown = []
        count = 0
    }

    /// The newest lines at this level or above, oldest first, whatever the window filters.
    func last(_ count: Int, atLeast level: LogLine.Level) -> [String] {
        Array(all.reversed().lazy.filter { $0.line.level >= level }.prefix(count)).reversed().map { String($0.text.prefix(500)) }
    }

    private func filter() { shown = all.filter(matches) }

    private func matches(_ entry: Entry) -> Bool {
        let line = entry.line
        return line.level >= minimum
            && (search.isEmpty || line.tag.localizedStandardContains(search) || line.msg.localizedStandardContains(search))
    }

    private static let formatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "HH:mm:ss.SSS"
        return formatter
    }()

    static func clock(_ time: Date) -> String { formatter.string(from: time) }
}
