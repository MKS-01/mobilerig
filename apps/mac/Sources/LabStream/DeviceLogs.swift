import Foundation

/// One line of a device's log: Android's logcat, or what an installed app logs on a simulator.
public struct LogLine: Decodable, Sendable, Equatable {
    /// From chatty to fatal, by the wire's letters.
    public enum Level: String, Decodable, Sendable, CaseIterable, Comparable {
        case verbose = "V", debug = "D", info = "I", warning = "W", error = "E", fatal = "F"

        private var rank: Int { Self.allCases.firstIndex(of: self)! }
        public static func < (a: Level, b: Level) -> Bool { a.rank < b.rank }
    }

    package init(t: Double, level: Level, tag: String, pid: Int, msg: String) {
        (self.t, self.level, self.tag, self.pid, self.msg) = (t, level, tag, pid, msg)
    }

    /// Milliseconds since 1970, on the device's clock.
    let t: Double
    public let level: Level
    public let tag: String
    public let pid: Int
    public let msg: String

    public var time: Date { Date(timeIntervalSince1970: t / 1000) }
}

/// The rig's log messages, left as text: reading them is not work for the queue that shows pictures.
public enum LogEvent: Sendable {
    /// The rig is about to send its last lines again, so what is shown would be there twice.
    case restarted
    case batch(String)
    /// Lines this Mac read itself, from a phone on its Wi-Fi.
    case lines([LogLine])

    static let maxLines = 200
    /// How mobilerigd's messages begin; it writes the type first.
    static let start = #"{"type":"log","#

    @concurrent
    public static func lines(in batch: String) async -> [LogLine] {
        struct Wire: Decodable { let lines: [LogLine] }
        guard batch.utf8.count <= RigMessage.maxBytes,
            let wire = try? JSONDecoder().decode(Wire.self, from: Data(batch.utf8)), wire.lines.count <= maxLines
        else { return [] }
        return wire.lines
    }
}
