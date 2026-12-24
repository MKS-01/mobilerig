// H.264 as it goes to a viewer: Annex-B units, parameter sets in front of every key frame, and an SPS
// that says there is no reordering.
import Foundation

private let startCode = Data([0, 0, 0, 1])

/// Each NAL unit, without its start code, in an Annex-B buffer.
func nalUnits(_ annexB: Data) -> [Data] {
    let bytes = [UInt8](annexB)
    var units: [Data] = []
    var start: Int?
    var i = 0
    func take(_ end: Int) {
        guard let from = start else { return }
        // A 4-byte start code leaves a trailing 0x00 on the unit before it.
        var to = end
        while to > from, bytes[to - 1] == 0 { to -= 1 }
        units.append(Data(bytes[from..<to]))
    }
    while i + 2 < bytes.count {
        if bytes[i] == 0, bytes[i + 1] == 0, bytes[i + 2] == 1 {
            take(i)
            i += 3
            start = i
        } else {
            i += 1
        }
    }
    if let from = start, from < bytes.count { units.append(Data(bytes[from...])) }
    return units
}

/// Puts the two halves of a stream together: parameter sets, then every frame that needs them.
struct FrameAssembler {
    private var parameterSets = Data()

    /// The encoder's SPS and PPS, in Annex-B; the SPS gets the "no reordering" VUI.
    mutating func configure(_ config: Data) {
        parameterSets = nalUnits(config).reduce(into: Data()) { out, nal in
            out.append(startCode)
            out.append((nal.first ?? 0) & 0x1F == 7 ? withLowLatencyVUI(nal) : nal)
        }
    }

    /// A key frame must decode on its own.
    func frame(_ payload: Data, key: Bool) -> EncodedFrame {
        EncodedFrame(key: key, annexB: key ? parameterSets + payload : payload)
    }
}

/// MobileRig's own video framing (docs/PROTOCOL.md): `MRV1`, then messages of a kind, a big-endian size and
/// that many bytes. A phone sends it, and so does `mobilerigd sim`.
enum VideoKind: UInt8 {
    /// Two 32-bit numbers, before the first picture and after each turn.
    case size = 1
    /// SPS and PPS, Annex B.
    case config, key, picture

    static let start = Data("MRV1".utf8)
    static let header = 5

    func message(_ payload: Data) -> Data {
        var out = Data([rawValue])
        withUnsafeBytes(of: UInt32(payload.count).bigEndian) { out.append(contentsOf: $0) }
        return out + payload
    }
}

/// Reads that framing, in any pieces.
struct PacketParser {
    struct Broken: Error {
        let words: String
    }

    /// Far past what an encoder sends: a longer packet means a bad stream.
    static let longest = 8 * 1024 * 1024
    private var buffer = Data()
    private var hasStarted = false
    private var assembler = FrameAssembler()

    /// Called when a capture session starts (the first frame, a rotation).
    var onSession: ((_ width: Int, _ height: Int) -> Void)?

    mutating func push(_ chunk: Data) throws -> [EncodedFrame] {
        buffer.append(chunk)
        let bytes = buffer
        var at = bytes.startIndex
        func word(_ from: Int) -> Int { (0..<4).reduce(0) { $0 << 8 | Int(bytes[from + $1]) } }
        if !hasStarted {
            guard bytes.count >= VideoKind.start.count else { return [] }
            guard bytes.prefix(VideoKind.start.count) == VideoKind.start else { throw Broken(words: "that is not a screen's video") }
            hasStarted = true
            at += VideoKind.start.count
        }
        var frames: [EncodedFrame] = []
        while bytes.endIndex - at >= VideoKind.header {
            let size = word(at + 1), from = at + VideoKind.header
            guard let kind = VideoKind(rawValue: bytes[at]) else { throw Broken(words: "the video has an unknown message") }
            guard size <= (kind == .size ? 8 : Self.longest) else { throw Broken(words: "the video has an oversized packet") }
            guard bytes.endIndex - from >= size else { break }
            at = from + size
            switch kind {
            case .size:
                guard size == 8, (1...16384).contains(word(from)), (1...16384).contains(word(from + 4)) else {
                    throw Broken(words: "the video has an impossible screen size")
                }
                onSession?(word(from), word(from + 4))
            case .config: assembler.configure(Data(bytes[from..<at]))
            case .key, .picture: frames.append(assembler.frame(Data(bytes[from..<at]), key: kind == .key))
            }
        }
        buffer = Data(bytes[at...])
        return frames
    }
}

// MARK: The SPS

// Without a VUI a decoder must assume the worst and holds several frames before showing the first;
// VideoToolbox writes none. The same idea as WebRTC's SpsVuiRewriter.

/// RBSP <-> NAL: remove or insert the emulation-prevention bytes (00 00 03).
func unescapeRBSP(_ nal: Data) -> [UInt8] {
    var out: [UInt8] = [], zeros = 0
    for byte in nal {
        if zeros >= 2, byte == 3 {
            zeros = 0
            continue
        }
        out.append(byte)
        zeros = byte == 0 ? zeros + 1 : 0
    }
    return out
}

func escapeRBSP(_ rbsp: [UInt8]) -> Data {
    var out = Data(), zeros = 0
    for byte in rbsp {
        if zeros >= 2, byte <= 3 {
            out.append(3)
            zeros = 0
        }
        out.append(byte)
        zeros = byte == 0 ? zeros + 1 : 0
    }
    return out
}

private struct BitReader {
    struct Ended: Error {}
    let bytes: [UInt8]
    var position = 0

    mutating func bit() throws -> Int {
        guard position >> 3 < bytes.count else { throw Ended() }
        let b = Int(bytes[position >> 3] >> (7 - (position & 7))) & 1
        position += 1
        return b
    }
    mutating func bits(_ n: Int) throws -> Int {
        var v = 0
        for _ in 0..<n { v = v << 1 | (try bit()) }
        return v
    }
    @discardableResult
    mutating func ue() throws -> Int {
        var zeros = 0
        while try bit() == 0 {
            zeros += 1
            if zeros > 31 { throw Ended() }
        }
        return (1 << zeros) - 1 + (try bits(zeros))
    }
}

private struct BitWriter {
    private var out: [UInt8] = [], current: UInt8 = 0, count = 0

    mutating func bit(_ b: Int) {
        current = current << 1 | UInt8(b & 1)
        count += 1
        if count == 8 {
            out.append(current)
            (current, count) = (0, 0)
        }
    }
    mutating func bits(_ v: Int, _ n: Int) {
        for i in stride(from: n - 1, through: 0, by: -1) { bit(v >> i) }
    }
    mutating func ue(_ v: Int) {
        let length = Int.bitWidth - 1 - (v + 1).leadingZeroBitCount
        for _ in 0..<length { bit(0) }
        bits(v + 1, length + 1)
    }
    /// rbsp_trailing_bits: a 1, then zeros to the byte boundary.
    mutating func finish() -> [UInt8] {
        bit(1)
        while count != 0 { bit(0) }
        return out
    }
}

// Profiles whose SPS carries chroma and bit-depth fields (spec 7.3.2.1.1).
private let highProfiles: Set<UInt8> = [100, 110, 122, 244, 44, 83, 86, 118, 128, 138, 139, 134, 135]

/// The SPS NAL (header byte included, no start code) with a VUI that declares no reordering. One that
/// has a VUI already, or a profile this does not read, comes back unchanged.
func withLowLatencyVUI(_ sps: Data) -> Data {
    // An SPS that can't be read still plays, with the decoder's usual delay.
    (try? rewrite(sps)) ?? sps
}

private func rewrite(_ sps: Data) throws -> Data {
    let header = [UInt8](sps.prefix(2))
    guard header.count == 2, !highProfiles.contains(header[1]) else { return sps }
    var r = BitReader(bytes: unescapeRBSP(Data(sps.dropFirst())))
    _ = try r.bits(24)  // profile_idc, constraint flags, level_idc
    try r.ue()  // seq_parameter_set_id
    try r.ue()  // log2_max_frame_num_minus4
    let pocType = try r.ue()
    if pocType == 0 {
        try r.ue()
    } else if pocType == 1 {
        _ = try r.bit()
        try r.ue()
        try r.ue()
        for _ in 0..<(try r.ue()) { try r.ue() }
    }
    let maxRefFrames = try r.ue()
    _ = try r.bit()  // gaps_in_frame_num_value_allowed_flag
    try r.ue()  // pic_width_in_mbs_minus1
    try r.ue()  // pic_height_in_map_units_minus1
    if try r.bit() == 0 { _ = try r.bit() }  // frame_mbs_only_flag, else mb_adaptive_frame_field_flag
    _ = try r.bit()  // direct_8x8_inference_flag
    if try r.bit() == 1 {
        for _ in 0..<4 { try r.ue() }  // frame cropping offsets
    }
    let vuiFlagAt = r.position
    if try r.bit() == 1 { return sps }

    // Every bit before vui_parameters_present_flag, then our VUI.
    var copy = BitReader(bytes: r.bytes)
    var w = BitWriter()
    for _ in 0..<vuiFlagAt { w.bit(try copy.bit()) }
    w.bit(1)  // vui_parameters_present_flag
    for _ in 0..<8 { w.bit(0) }  // aspect ratio, overscan, video signal, chroma, timing, two HRDs, pic struct
    w.bit(1)  // bitstream_restriction_flag
    w.bit(1)  // motion_vectors_over_pic_boundaries_flag
    w.ue(2)  // max_bytes_per_pic_denom (spec default)
    w.ue(1)  // max_bits_per_mb_denom (spec default)
    w.ue(16)  // log2_max_mv_length_horizontal
    w.ue(16)  // log2_max_mv_length_vertical
    w.ue(0)  // max_num_reorder_frames: show each frame as soon as it decodes
    w.ue(max(1, maxRefFrames))  // max_dec_frame_buffering
    return Data([header[0]]) + escapeRBSP(w.finish())
}
