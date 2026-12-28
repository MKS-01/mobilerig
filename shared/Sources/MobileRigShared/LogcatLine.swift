/// One line of `adb logcat -v epoch`: "  1734412345.123  1234  1256 I Tag     : message".
public struct LogcatLine: Equatable, Sendable {
    /// Milliseconds since 1970, on the device's clock.
    public let t: Int
    /// V, D, I, W, E or F.
    public let level: String
    public let tag: String
    public let pid: Int
    public let msg: String

    /// Nil for a header ("--------- beginning of main"). By hand: a phone can log thousands of lines a second,
    /// and a pattern took 50 µs for each.
    public static func read(_ raw: Substring) -> LogcatLine? {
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
                at < text.count, "VDIWEF".utf8.contains(text[at])
            else { return nil }
            let level = String(UnicodeScalar(text[at]))
            at += 1
            guard skipSpaces() else { return nil }
            // The tag is padded, and ends at the first ": ".
            guard let colon = (at..<text.count).first(where: { text[$0] == UInt8(ascii: ":") && $0 + 1 < text.count && text[$0 + 1] == UInt8(ascii: " ") })
            else { return nil }
            var end = colon
            while end > at, isSpace(text[end - 1]) { end -= 1 }
            return LogcatLine(
                t: seconds.value * 1000 + millis.value, level: level, tag: String(decoding: text[at..<end], as: UTF8.self), pid: pid.value,
                msg: String(decoding: text[(colon + 2)...], as: UTF8.self))
        }
    }
}
