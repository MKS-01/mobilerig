import Foundation

/// One binary message on `/v1/stream`. The layout is in docs/PROTOCOL.md.
struct VideoFrame {
    /// The largest message the wire allows (LIMITS.videoFrameBytes in server/packages/protocol).
    static let maxBytes = 2 * 1024 * 1024
    private static let headerBytes = 10

    let isKey: Bool
    /// One H.264 access unit, Annex-B.
    let annexB: [UInt8]

    /// Nil for anything that is not a well-formed video frame.
    init?(message: Data) {
        guard message.count > Self.headerBytes, message.count <= Self.maxBytes else { return nil }
        let bytes = [UInt8](message)
        guard bytes[0] == 1, bytes[1] & ~1 == 0 else { return nil }
        isKey = bytes[1] & 1 == 1
        annexB = Array(bytes[Self.headerBytes...])
    }
}

/// An access unit the way VideoToolbox takes it: parameter sets apart, and each NAL unit
/// behind its length instead of a start code.
package struct AccessUnit {
    package private(set) var sps: Data?
    package private(set) var pps: Data?
    package private(set) var lengthPrefixed: [UInt8] = []

    package init(annexB: [UInt8]) {
        lengthPrefixed.reserveCapacity(annexB.count + 16)
        for nal in Self.nalUnits(in: annexB) {
            guard let header = nal.first else { continue }
            switch header & 0x1f {
            case 7: sps = Data(nal)
            case 8: pps = Data(nal)
            case 9: continue // access unit delimiter: says nothing the framing doesn't
            default:
                withUnsafeBytes(of: UInt32(nal.count).bigEndian) { lengthPrefixed.append(contentsOf: $0) }
                lengthPrefixed.append(contentsOf: nal)
            }
        }
    }

    /// Each NAL unit without its start code, as server/packages/stream/src/codec.ts splits them.
    static func nalUnits(in bytes: [UInt8]) -> [ArraySlice<UInt8>] {
        var units: [ArraySlice<UInt8>] = []
        var start: Int?
        var i = 0
        while i + 2 < bytes.count {
            // Most positions can't begin a start code: look at the third byte first.
            if bytes[i + 2] > 1 {
                i += 3
            } else if bytes[i] == 0, bytes[i + 1] == 0, bytes[i + 2] == 1 {
                if let start { units.append(trimmingZeros(bytes[start..<i])) }
                i += 3
                start = i
            } else {
                i += 1
            }
        }
        if let start, start < bytes.count { units.append(bytes[start...]) }
        return units
    }

    // A 4-byte start code leaves a trailing 0x00 on the NAL unit before it.
    private static func trimmingZeros(_ nal: ArraySlice<UInt8>) -> ArraySlice<UInt8> {
        var nal = nal
        while nal.last == 0 { nal.removeLast() }
        return nal
    }
}
