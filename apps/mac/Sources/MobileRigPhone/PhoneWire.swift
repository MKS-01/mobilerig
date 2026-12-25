import Foundation

/// MobileRig's video framing (docs/PROTOCOL.md), as the program on an Android phone and `mobilerig-iphone` send
/// it. The rig reads the same one (server/Sources/Server/Video/H264.swift).
struct PhoneVideo {
    enum Item: Equatable {
        /// The first picture's size, and after each turn of the phone.
        case size(width: Int, height: Int)
        /// SPS and PPS, Annex-B.
        case config([UInt8])
        case frame([UInt8])
    }

    struct Bad: Error {}

    /// A phone's encoder never sends a packet near this; a bigger length means a bad stream.
    static let maxPacket = 8 * 1024 * 1024
    private static let start = Array("MRV1".utf8)
    private static let header = 5

    private var buffer: [UInt8] = []
    private var isStarted = false

    /// What came, in any pieces.
    mutating func push(_ bytes: Data) throws -> [Item] {
        buffer.append(contentsOf: bytes)
        var at = 0
        var items: [Item] = []
        if !isStarted {
            guard buffer.count >= Self.start.count else { return [] }
            guard buffer.starts(with: Self.start) else { throw Bad() }
            (isStarted, at) = (true, Self.start.count)
        }
        while buffer.count - at >= Self.header {
            let (kind, size, from) = (buffer[at], number(at + 1), at + Self.header)
            guard (1...4).contains(kind), size <= (kind == 1 ? 8 : Self.maxPacket) else { throw Bad() }
            guard buffer.count - from >= size else { break }
            at = from + size
            switch kind {
            case 1:
                guard size == 8, (1...16384).contains(number(from)), (1...16384).contains(number(from + 4)) else { throw Bad() }
                items.append(.size(width: number(from), height: number(from + 4)))
            case 2: items.append(.config(Array(buffer[from..<at])))
            default: items.append(.frame(Array(buffer[from..<at])))
            }
        }
        buffer.removeFirst(at)
        return items
    }

    private func number(_ at: Int) -> Int { buffer[at..<at + 4].reduce(0) { $0 << 8 | Int($1) } }
}

/// What the program on an Android phone is told to do, big-endian. The rig has the same for a phone on its USB.
enum PhoneMessage {
    enum Phase: UInt8 { case down = 0, move, up }

    /// Android's keycodes for the names a window sends; anything else printable is typed as text.
    static let keycodes: [String: UInt16] = [
        "GoBack": 4, "GoHome": 3, "AppSwitch": 187, "Enter": 66, "Backspace": 67, "Delete": 112, "Tab": 61,
        "Escape": 111, "ArrowUp": 19, "ArrowDown": 20, "ArrowLeft": 21, "ArrowRight": 22,
    ]

    /// `x` and `y` are fractions of the screen, so a turn on the way can't put them outside it.
    static func touch(_ phase: Phase, x: Double, y: Double) -> Data {
        func part(_ value: Double) -> [UInt8] { short(UInt16((min(1, max(0, value)) * 65535).rounded())) }
        return Data([1, phase.rawValue, 0] + part(x) + part(y)) // the 0: one finger
    }

    static func key(down: Bool, code: UInt16) -> Data { Data([2, down ? 1 : 0] + short(code)) }

    static func text(_ text: String) -> Data {
        let bytes = Array(text.prefix(300).utf8.prefix(1200))
        return Data([3] + short(UInt16(bytes.count)) + bytes)
    }

    /// Said for each picture that has arrived, so the phone knows when the link is slow and sends less.
    static let gotPicture = Data([4])

    private static func short(_ value: UInt16) -> [UInt8] { [UInt8(value >> 8), UInt8(truncatingIfNeeded: value)] }
}
