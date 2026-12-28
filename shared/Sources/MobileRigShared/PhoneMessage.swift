import Foundation

/// What our program on an Android phone (native/mobilerig-android) is told to do, big-endian: by the rig for a phone on its USB,
/// by the app for one on Wi-Fi. The bytes are in docs/PROTOCOL.md.
public enum PhoneMessage {
    public enum Phase: UInt8, Sendable { case down = 0, move, up }

    /// `x` and `y` are fractions of the screen, so a turn on the way can't put them outside it.
    public static func touch(_ phase: Phase, finger: Int = 0, x: Double, y: Double) -> Data {
        func part(_ value: Double) -> [UInt8] { short(UInt16((min(1, max(0, value)) * 65535).rounded())) }
        return Data([1, phase.rawValue, UInt8(clamping: finger)] + part(x) + part(y))
    }

    public static func key(down: Bool, _ code: UInt16) -> Data { Data([2, down ? 1 : 0] + short(code)) }

    /// The phone takes 1200 bytes at most, and a scalar is never more than 4.
    public static func text(_ text: String) -> Data {
        let bytes = [UInt8](String(String.UnicodeScalarView(text.unicodeScalars.prefix(300))).utf8)
        return Data([3] + short(UInt16(bytes.count)) + bytes)
    }

    /// Said for each picture that has arrived, so the phone knows when the link is slow and sends less.
    public static let gotPicture = Data([4])

    /// Android's keycodes for the names a window sends; anything else printable is typed as text.
    public static let keycodes: [String: UInt16] = [
        "GoBack": 4, "GoHome": 3, "AppSwitch": 187, "Enter": 66, "Backspace": 67, "Delete": 112, "Tab": 61,
        "Escape": 111, "ArrowUp": 19, "ArrowDown": 20, "ArrowLeft": 21, "ArrowRight": 22,
    ]

    private static func short(_ value: UInt16) -> [UInt8] { [UInt8(value >> 8), UInt8(truncatingIfNeeded: value)] }
}

/// How adb starts that program. Nothing is installed on the phone.
public enum PhoneProgram {
    /// Where it is copied to.
    public static let path = "/data/local/tmp/mobilerig-android.jar"

    /// The shell line that starts it. Every value here is ours, not a user's.
    public static func start(_ name: String) -> String { "CLASSPATH=\(path) app_process / io.github.mks01.mobilerig.Main \(name)" }

    /// A new one each time: a program from before may still be ending.
    public static func newName() -> String { "mobilerig_" + String(format: "%016llx", UInt64.random(in: .min ... .max)) }
}
