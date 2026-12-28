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
