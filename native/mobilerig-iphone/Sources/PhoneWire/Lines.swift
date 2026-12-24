import Foundation

/// What the app reads: MobileRig's video framing (docs/PROTOCOL.md), as an Android phone sends it.
public enum Frame {
    public static let start = Data("MRV1".utf8)

    public static func size(width: Int, height: Int) -> Data { message(1, word(UInt32(width)) + word(UInt32(height))) }
    public static func config(_ bytes: [UInt8]) -> Data { message(2, Data(bytes)) }
    public static func picture(_ picture: Picture) -> Data { message(picture.isKey ? 3 : 4, Data(picture.slices)) }

    private static func message(_ kind: UInt8, _ payload: Data) -> Data { Data([kind]) + word(UInt32(payload.count)) + payload }
    private static func word(_ value: UInt32) -> Data { withUnsafeBytes(of: value.bigEndian) { Data($0) } }
}

/// What the app says, one command a line.
public enum Command: Equatable {
    public enum Phase: String { case down = "d", move = "m", up = "u" }
    /// HID usage page 7, and whether shift is held.
    case key(usage: Int, shift: Bool)
    case touch(Phase, x: Double, y: Double)
    case home, switcher

    /// `t d|m|u <x> <y>`, `n <key name>`, `c <character's code>`, `h` or `s`. Nil for anything else.
    public init?(_ line: String) {
        let words = line.split(separator: " ").map(String.init)
        switch (words.first, words.count) {
        case ("t", 4):
            guard let phase = Phase(rawValue: words[1]), let x = Double(words[2]), let y = Double(words[3]),
                (0...1).contains(x), (0...1).contains(y)
            else { return nil }
            self = .touch(phase, x: x, y: y)
        case ("n", 2):
            guard let usage = Self.named[words[1]] else { return nil }
            self = .key(usage: usage, shift: false)
        case ("c", 2):
            guard let code = UInt32(words[1]), let scalar = Unicode.Scalar(code), let key = Self.typed(Character(scalar))
            else { return nil }
            self = .key(usage: key.0, shift: key.1)
        case ("h", 1): self = .home
        case ("s", 1): self = .switcher
        default: return nil
        }
    }

    // USB HID Usage Tables, keyboard page (0x07), for the US layout.
    private static let named: [String: Int] = [
        "Enter": 0x28, "Escape": 0x29, "Backspace": 0x2A, "Tab": 0x2B, "Home": 0x4A, "PageUp": 0x4B, "Delete": 0x4C,
        "End": 0x4D, "PageDown": 0x4E, "ArrowRight": 0x4F, "ArrowLeft": 0x50, "ArrowDown": 0x51, "ArrowUp": 0x52,
    ]

    /// Each run of keys follows the table's own order, plain and with shift.
    private static let runs: [(first: Int, plain: String, shifted: String)] = [
        (0x04, "abcdefghijklmnopqrstuvwxyz", "ABCDEFGHIJKLMNOPQRSTUVWXYZ"),
        (0x1E, "1234567890", "!@#$%^&*()"),
        (0x2C, " -=[]\\", " _+{}|"),
        (0x33, ";'`,./", ":\"~<>?"),
    ]

    private static func typed(_ character: Character) -> (Int, Bool)? {
        for run in runs {
            if let at = Array(run.plain).firstIndex(of: character) { return (run.first + at, false) }
            if let at = Array(run.shifted).firstIndex(of: character) { return (run.first + at, true) }
        }
        return nil
    }
}
