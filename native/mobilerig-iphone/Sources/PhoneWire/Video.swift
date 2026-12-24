import Foundation

/// What was agreed with the phone.
public struct Session: Sendable {
    public let payload: UInt8
    public let macSource: UInt32
    public let phoneSource: UInt32
    public let phonePort: UInt16

    public init(payload: UInt8, macSource: UInt32, phoneSource: UInt32, phonePort: UInt16) {
        (self.payload, self.macSource, self.phoneSource, self.phonePort) = (payload, macSource, phoneSource, phonePort)
    }
}

/// One RTP packet (RFC 3550, 5.1) of the phone's video. Nil for anything else.
public struct Packet {
    let sequence: UInt16
    let timestamp: UInt32
    /// The last one of its picture.
    let isLast: Bool
    public let payload: ArraySlice<UInt8>

    public init?(_ bytes: [UInt8], of session: Session) {
        guard bytes.count > 12, bytes[0] >> 6 == 2, bytes[1] & 0x7F == session.payload, bytes.word(8) == session.phoneSource
        else { return nil }
        var start = 12 + 4 * Int(bytes[0] & 0x0F)
        if bytes[0] & 0x10 != 0 {
            guard start + 4 <= bytes.count else { return nil }
            start += 4 + 4 * Int(bytes.half(start + 2))
        }
        let padding = bytes[0] & 0x20 != 0 ? Int(bytes[bytes.count - 1]) : 0
        guard start < bytes.count - padding else { return nil }
        (sequence, timestamp, isLast) = (bytes.half(2), bytes.word(4), bytes[1] & 0x80 != 0)
        payload = bytes[start..<bytes.count - padding]
    }
}

public struct Picture: Equatable {
    public let isKey: Bool
    public let timestamp: UInt32
    /// SPS and PPS, Annex B, with a key picture.
    public let config: [UInt8]?
    /// Annex B.
    public let slices: [UInt8]
}

/// H.264 pictures out of RTP packets (RFC 6184, packetization mode 1). A picture with a hole in it is never
/// passed on, nor one that builds on it: after a loss nothing goes out until a key picture.
public struct Assembler {
    private struct Unit {
        let timestamp: UInt32
        var isDamaged: Bool
        var isKey = false
        var slices: [UInt8] = []
        /// The unit being put together from fragments.
        var fragment: [UInt8]?
    }

    /// The app takes no picture larger than this.
    static let largest = 8 * 1024 * 1024
    /// How long, and for how many packets, a missing one may still turn up. Nothing waits unless one is missing.
    private static let patience = (seconds: 0.03, packets: 32)

    /// A picture was lost, so the phone must be asked for a key picture.
    public private(set) var needsKey = false
    /// The last key picture came with no parameter sets, nor any before it.
    public private(set) var hasUnreadableKey = false

    private var next: UInt16?
    private var early: [UInt16: Packet] = [:]
    private var missingSince: Double?
    private var isAfterGap = false
    private var isWaiting = true
    private var unit: Unit?
    private var sps: [UInt8] = []
    private var pps: [UInt8] = []

    public init() {}

    /// Called with nil too, so that a gap does not wait for a packet a still screen never sends.
    public mutating func push(_ packet: Packet?, at now: Double) -> [Picture] {
        var out: [Picture] = []
        if let packet {
            // One from before what is out already is late or a copy.
            guard Int16(bitPattern: packet.sequence &- (next ?? packet.sequence)) >= 0 else { return [] }
            if next == nil { next = packet.sequence }
            early[packet.sequence] = packet
            drain(&out)
        }
        if early.isEmpty {
            missingSince = nil
        } else if early.count > Self.patience.packets || now - (missingSince ?? now) >= Self.patience.seconds {
            lose()
            drain(&out)
            missingSince = early.isEmpty ? nil : now
        } else if missingSince == nil {
            missingSince = now
        }
        return out
    }

    private mutating func drain(_ out: inout [Picture]) {
        while let at = next, let packet = early.removeValue(forKey: at) {
            next = at &+ 1
            take(packet, &out)
        }
    }

    /// Gives up on the missing packets and goes on from the first one that is here.
    private mutating func lose() {
        guard let from = next else { return }
        next = early.keys.min { $0 &- from < $1 &- from }
        (isWaiting, needsKey, isAfterGap) = (true, true, true)
        unit?.isDamaged = true
    }

    private mutating func take(_ packet: Packet, _ out: inout [Picture]) {
        if unit?.timestamp != packet.timestamp {
            finish(&out)
            // Its first packets may be the lost ones.
            unit = Unit(timestamp: packet.timestamp, isDamaged: isAfterGap)
        }
        isAfterGap = false
        unpack(packet.payload)
        if packet.isLast { finish(&out) }
    }

    private mutating func unpack(_ payload: ArraySlice<UInt8>) {
        let (head, first) = (payload[payload.startIndex], payload.startIndex)
        switch head & 0x1F {
        case 18: // Apple's own: the parameter sets as MP4 keeps them, once, before the first key picture
            if let sets = Self.parameterSets(in: Array(payload)) { (sps, pps) = sets }
        case 1...23:
            add(payload)
        case 24: // STAP-A: several units, each after its size
            var at = first + 1
            while at + 2 <= payload.endIndex {
                let size = Int(payload[at]) << 8 | Int(payload[at + 1])
                guard size > 0, at + 2 + size <= payload.endIndex else { return damage() }
                add(payload[at + 2..<at + 2 + size])
                at += 2 + size
            }
        case 28: // FU-A: a piece of one unit
            guard payload.count > 2 else { return damage() }
            let (piece, body) = (payload[first + 1], payload[(first + 2)...])
            if piece & 0x80 != 0 { unit?.fragment = [head & 0xE0 | piece & 0x1F] }
            guard let had = unit?.fragment?.count, had + body.count <= Self.largest else { return damage() }
            unit?.fragment?.append(contentsOf: body)
            if piece & 0x40 != 0, let whole = unit?.fragment {
                unit?.fragment = nil
                add(whole[...])
            }
        default:
            damage()
        }
    }

    /// Four bytes, then an `avc1` entry (ISO/IEC 14496-12) with an `avcC` box (14496-15) in it. The first of each set.
    private static func parameterSets(in bytes: [UInt8]) -> (sps: [UInt8], pps: [UInt8])? {
        func box(_ at: Int, _ name: String, within end: Int) -> Int? {
            guard at + 8 <= end, bytes[at + 4..<at + 8].elementsEqual(name.utf8) else { return nil }
            let size = Int(bytes.word(at))
            return size >= 8 && size <= end - at ? at + size : nil
        }
        // The entry's own fields take 86 bytes, and what is before the sets in `avcC` takes 5.
        guard let entry = box(4, "avc1", within: bytes.count), let end = box(90, "avcC", within: entry) else { return nil }
        var at = 90 + 8 + 5
        func first(_ type: UInt8, countMask: UInt8) -> [UInt8]? {
            guard at < end else { return nil }
            let count = bytes[at] & countMask
            at += 1
            var found: [UInt8]?
            for _ in 0..<count {
                guard at + 2 <= end else { return nil }
                let size = Int(bytes.half(at))
                guard size > 0, at + 2 + size <= end, bytes[at + 2] & 0x1F == type else { return nil }
                if found == nil { found = Array(bytes[at + 2..<at + 2 + size]) }
                at += 2 + size
            }
            return found
        }
        guard let sps = first(7, countMask: 0x1F), let pps = first(8, countMask: 0xFF) else { return nil }
        return (sps, pps)
    }

    private mutating func damage() {
        unit?.fragment = nil
        unit?.isDamaged = true
    }

    private mutating func add(_ nal: ArraySlice<UInt8>) {
        switch nal[nal.startIndex] & 0x1F {
        case 7: sps = Array(nal)
        case 8: pps = Array(nal)
        case let type where (1...5).contains(type):
            guard (unit?.slices.count ?? 0) + nal.count + 4 <= Self.largest else { return damage() }
            if type == 5 { unit?.isKey = true }
            unit?.slices += [0, 0, 0, 1] + nal
        default: break // nothing in it is shown
        }
    }

    private mutating func finish(_ out: inout [Picture]) {
        guard let done = unit else { return }
        unit = nil
        if done.isDamaged || done.fragment != nil {
            (isWaiting, needsKey) = (true, true)
            return
        }
        guard !done.slices.isEmpty else { return }
        if done.isKey { (isWaiting, needsKey) = (false, false) }
        guard !isWaiting else { return needsKey = true }
        let start: [UInt8] = [0, 0, 0, 1]
        let config = done.isKey && !sps.isEmpty && !pps.isEmpty ? start + sps + start + pps : nil
        if done.isKey { hasUnreadableKey = config == nil }
        out.append(Picture(isKey: done.isKey, timestamp: done.timestamp, config: config, slices: done.slices))
    }
}

extension [UInt8] {
    func half(_ at: Int) -> UInt16 { UInt16(self[at]) << 8 | UInt16(self[at + 1]) }
    func word(_ at: Int) -> UInt32 { UInt32(half(at)) << 16 | UInt32(half(at + 2)) }
}
