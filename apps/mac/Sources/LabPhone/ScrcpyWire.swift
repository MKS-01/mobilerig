import Foundation

/// scrcpy-server's bytes, for the version RigSetup pins. The rig reads and writes the same ones
/// (server/packages/stream/src/scrcpy.ts and server/packages/devices/src/android/scrcpy.ts).
struct ScrcpyVideo {
    enum Item: Equatable {
        /// A new capture session: the first one, and after each turn of the phone.
        case size(width: Int, height: Int)
        /// SPS and PPS, Annex-B.
        case config([UInt8])
        case frame([UInt8])
    }

    struct Bad: Error {}

    /// A phone's encoder never sends a packet near this; a bigger length means a bad stream.
    static let maxPacket = 8 * 1024 * 1024
    private static let nameBytes = 64
    private static let h264: [UInt8] = Array("h264".utf8)

    private var buffer: [UInt8] = []
    private var isStarted = false

    /// What came after the dummy byte, in any pieces.
    mutating func push(_ bytes: Data) throws -> [Item] {
        buffer.append(contentsOf: bytes)
        var at = 0
        var items: [Item] = []
        if !isStarted {
            // The phone's name, which is not used, then the codec.
            guard buffer.count >= Self.nameBytes + 4 else { return [] }
            guard Array(buffer[Self.nameBytes..<Self.nameBytes + 4]) == Self.h264 else { throw Bad() }
            isStarted = true
            at = Self.nameBytes + 4
        }
        while buffer.count - at >= 12 {
            let flags = buffer[at]
            if flags & 0x80 != 0 {
                let (width, height) = (number(at + 4), number(at + 8))
                guard (1...16384).contains(width), (1...16384).contains(height) else { throw Bad() }
                items.append(.size(width: width, height: height))
                at += 12
                continue
            }
            let size = number(at + 8)
            guard size <= Self.maxPacket else { throw Bad() }
            guard buffer.count - at - 12 >= size else { break }
            let payload = Array(buffer[(at + 12)..<(at + 12 + size)])
            items.append(flags & 0x40 != 0 ? .config(payload) : .frame(payload))
            at += 12 + size
        }
        buffer.removeFirst(at)
        return items
    }

    private func number(_ at: Int) -> Int { buffer[at..<at + 4].reduce(0) { $0 << 8 | Int($1) } }
}

/// What the phone is told to do, in scrcpy's control messages.
enum ScrcpyControl {
    enum Action: UInt8 { case down = 0, up = 1, move = 2 }

    /// Android's keycodes for the names a window sends; anything else printable is typed as text.
    static let keycodes: [String: Int32] = [
        "GoBack": 4, "GoHome": 3, "AppSwitch": 187, "Enter": 66, "Backspace": 67, "Delete": 112, "Tab": 61,
        "Escape": 111, "ArrowUp": 19, "ArrowDown": 20, "ArrowLeft": 21, "ArrowRight": 22,
    ]

    /// `x` and `y` are fractions of the screen.
    static func touch(_ action: Action, x: Double, y: Double, width: Int, height: Int) -> Data {
        var data = Data([2, action.rawValue])
        data.append(number: Int64(0)) // one finger
        data.append(number: Int32((min(1, max(0, x)) * Double(width - 1)).rounded()))
        data.append(number: Int32((min(1, max(0, y)) * Double(height - 1)).rounded()))
        data.append(number: UInt16(clamping: width))
        data.append(number: UInt16(clamping: height))
        data.append(number: UInt16(action == .up ? 0 : 0xffff)) // pressure
        data.append(number: Int64(0)) // no mouse buttons
        return data
    }

    static func key(_ action: Action, code: Int32) -> Data {
        var data = Data([0, action.rawValue])
        data.append(number: code)
        data.append(number: Int64(0)) // no repeat, no modifiers
        return data
    }

    static func text(_ text: String) -> Data {
        let bytes = Data(text.prefix(300).utf8)
        var data = Data([1])
        data.append(number: UInt32(bytes.count))
        data.append(bytes)
        return data
    }
}

extension Data {
    fileprivate mutating func append(number: some FixedWidthInteger) {
        Swift.withUnsafeBytes(of: number.bigEndian) { append(contentsOf: $0) }
    }
}
