// The phone's screen arrives as RTP (RFC 3550) of H.264 (RFC 6184), unencrypted inside the
// CoreDevice tunnel. Depacketizing adapted from tddworks/baguette (Apache-2.0, see NOTICE).
import Foundation

public struct Packet {
    let marker: Bool
    let sequence: UInt16
    let timestamp: UInt32
    let source: UInt32
    let payload: [UInt8]

    /// Nil for anything that is not the phone's video: too short, RTCP, or another source.
    public init?(_ data: [UInt8], from source: UInt32) {
        guard data.count >= 12, data[0] >> 6 == 2, !(200...207).contains(data[1]),
            data[1] & 0x7F == Offer.payloadType
        else { return nil }
        func word(_ at: Int) -> UInt32 { data[at..<at + 4].reduce(0) { $0 << 8 | UInt32($1) } }
        guard word(8) == source else { return nil }
        var start = 12 + Int(data[0] & 0x0F) * 4
        if data[0] & 0x10 != 0 {
            guard data.count >= start + 4 else { return nil }
            start += 4 + (Int(data[start + 2]) << 8 | Int(data[start + 3])) * 4
        }
        var end = data.count
        if data[0] & 0x20 != 0 { end -= Int(data[data.count - 1]) }
        guard start < end else { return nil }
        marker = data[1] & 0x80 != 0
        sequence = UInt16(data[2]) << 8 | UInt16(data[3])
        (timestamp, self.source) = (word(4), source)
        payload = Array(data[start..<end])
    }
}

/// One picture's NAL units.
public struct Picture {
    let nals: [[UInt8]]
    public let timestamp: UInt32

    static func type(_ nal: [UInt8]) -> UInt8 { (nal.first ?? 0) & 0x1F }
    public var isKey: Bool { nals.contains { Self.type($0) == 5 } }
    /// SPS and PPS in Annex-B, or nil unless the picture carries both.
    public var config: [UInt8]? {
        let sets = [7, 8].compactMap { type in nals.first { Self.type($0) == type } }
        return sets.count == 2 ? sets.flatMap { [0, 0, 0, 1] + $0 } : nil
    }
    /// The rest in Annex-B.
    public var slices: [UInt8] {
        nals.filter { ![7, 8, 9].contains(Self.type($0)) }.flatMap { [0, 0, 0, 1] + $0 }
    }
}

/// Puts packets back together. A picture that lost one is dropped whole, and nothing more goes out
/// until a key picture: a decoder fed around a gap paints a mosaic.
public struct Assembler {
    /// The same limit the app's parser has.
    static let maxPicture = 8 * 1024 * 1024

    private var nals: [[UInt8]] = []
    private var fragment: [UInt8]?
    private var size = 0
    private var timestamp: UInt32?
    private var last: UInt16?
    private var damaged = false
    /// SPS and PPS from the phone's last sample description.
    private var sets: [[UInt8]] = []
    public private(set) var needsKey = true

    public init() {}

    public mutating func push(_ packet: Packet) -> [Picture] {
        var done: [Picture] = []
        if let timestamp, timestamp != packet.timestamp, let picture = finish() { done.append(picture) }
        if let last, packet.sequence != last &+ 1 { (damaged, fragment) = (true, nil) }
        (last, timestamp) = (packet.sequence, packet.timestamp)
        take(packet.payload)
        if packet.marker, let picture = finish() { done.append(picture) }
        return done
    }

    private mutating func take(_ bytes: [UInt8]) {
        guard let first = bytes.first else { return }
        if first == 0x92 { return sets = Self.parameterSets(bytes) }
        size += bytes.count
        guard size <= Self.maxPicture else { return (damaged, nals, fragment) = (true, [], nil) }
        switch first & 0x1F {
        case 24: // STAP-A: several small ones
            var at = 1
            while at + 2 <= bytes.count {
                let length = Int(bytes[at]) << 8 | Int(bytes[at + 1])
                at += 2
                guard at + length <= bytes.count else { return damaged = true }
                nals.append(Array(bytes[at..<at + length]))
                at += length
            }
        case 28: // FU-A: a piece of a large one
            guard bytes.count >= 2 else { return damaged = true }
            if bytes[1] & 0x80 != 0 { fragment = [first & 0xE0 | bytes[1] & 0x1F] }
            guard fragment != nil else { return damaged = true }
            fragment!.append(contentsOf: bytes.dropFirst(2))
            if bytes[1] & 0x40 != 0 { nals.append(fragment!); fragment = nil }
        default:
            nals.append(bytes)
        }
    }

    private mutating func finish() -> Picture? {
        defer { (nals, fragment, damaged, size) = ([], nil, false, 0) }
        if damaged || fragment != nil {
            needsKey = true
            return nil
        }
        guard !nals.isEmpty, let timestamp else { return nil }
        var picture = Picture(nals: nals, timestamp: timestamp)
        if picture.isKey {
            needsKey = false
            if picture.config == nil { picture = Picture(nals: sets + nals, timestamp: timestamp) }
        }
        return needsKey ? nil : picture
    }

    /// The SPS and PPS of the avcC atom in the sample description sent ahead of the first picture.
    private static func parameterSets(_ bytes: [UInt8]) -> [[UInt8]] {
        let tag = Array("avcC".utf8)
        guard let at = bytes.indices.dropFirst(4).first(where: { bytes.dropFirst($0).starts(with: tag) }) else { return [] }
        let end = min(bytes.count, at - 4 + bytes[(at - 4)..<at].reduce(0) { $0 << 8 | Int($1) })
        var offset = at + 9
        var sets: [[UInt8]] = []
        for mask in [0x1F, 0xFF] {
            guard offset < end else { return [] }
            let count = Int(bytes[offset]) & mask
            offset += 1
            for _ in 0..<count {
                guard offset + 2 <= end else { return [] }
                let length = Int(bytes[offset]) << 8 | Int(bytes[offset + 1])
                offset += 2
                guard offset + length <= end else { return [] }
                sets.append(Array(bytes[offset..<offset + length]))
                offset += length
            }
        }
        return sets
    }
}
