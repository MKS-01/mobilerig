import Foundation

/// What the app reads and writes: scrcpy's video framing on the way out, as for a simulator, and one
/// command a line on the way in.
public enum Frame {
    /// The name field (unused) and the codec.
    public static let start = Data(count: 64) + Data("h264".utf8)

    public static func size(width: Int, height: Int) -> Data {
        word(0x8000_0000) + word(UInt32(width)) + word(UInt32(height))
    }

    public static func config(_ bytes: [UInt8]) -> Data { packet(flags: 0x40, timestamp: 0, bytes) }

    public static func picture(_ picture: Picture) -> Data {
        packet(flags: picture.isKey ? 0x20 : 0, timestamp: picture.timestamp, picture.slices)
    }

    private static func packet(flags: UInt32, timestamp: UInt32, _ bytes: [UInt8]) -> Data {
        word(flags << 24) + word(timestamp) + word(UInt32(bytes.count)) + Data(bytes)
    }

    private static func word(_ value: UInt32) -> Data { withUnsafeBytes(of: value.bigEndian) { Data($0) } }
}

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

    // The key tables are from agrim0312/ios-remote-screen (MIT, see NOTICE).
    private static let named: [String: Int] = [
        "Enter": 0x28, "Escape": 0x29, "Backspace": 0x2A, "Tab": 0x2B, "Delete": 0x4C, "Home": 0x4A,
        "End": 0x4D, "PageUp": 0x4B, "PageDown": 0x4E, "ArrowRight": 0x4F, "ArrowLeft": 0x50,
        "ArrowDown": 0x51, "ArrowUp": 0x52,
    ]

    /// A US keyboard's key for a character.
    private static func typed(_ character: Character) -> (Int, Bool)? {
        if let usage = plain[character] { return (usage, false) }
        if character.isUppercase, let usage = plain[Character(character.lowercased())] { return (usage, true) }
        if let base = shifted[character], let usage = plain[base] { return (usage, true) }
        return nil
    }

    private static let plain: [Character: Int] = {
        var keys: [Character: Int] = [
            " ": 0x2C, "-": 0x2D, "=": 0x2E, "[": 0x2F, "]": 0x30, "\\": 0x31, ";": 0x33, "'": 0x34,
            "`": 0x35, ",": 0x36, ".": 0x37, "/": 0x38, "0": 0x27,
        ]
        for (i, c) in "abcdefghijklmnopqrstuvwxyz".enumerated() { keys[c] = 0x04 + i }
        for (i, c) in "123456789".enumerated() { keys[c] = 0x1E + i }
        return keys
    }()

    private static let shifted: [Character: Character] = [
        "!": "1", "@": "2", "#": "3", "$": "4", "%": "5", "^": "6", "&": "7", "*": "8", "(": "9", ")": "0",
        "_": "-", "+": "=", "{": "[", "}": "]", "|": "\\", ":": ";", "\"": "'", "~": "`", "<": ",", ">": ".", "?": "/",
    ]
}
