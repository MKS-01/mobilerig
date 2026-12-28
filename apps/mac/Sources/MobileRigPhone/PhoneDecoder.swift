import CoreVideo
import MobileRigStream

/// The pictures of a phone this Mac reaches itself, decoded as they come. Used from its engine's queue only.
struct PhoneDecoder {
    private var decoder: VideoDecoder?
    /// Bumped with every new decoder, so a late picture from an old one is never shown.
    private var generation = 0

    mutating func configure(_ bytes: [UInt8]) throws {
        let sets = AccessUnit(annexB: bytes)
        guard let sps = sets.sps, let pps = sets.pps, let format = VideoDecoder.format(sps: sps, pps: pps), format != decoder?.format
        else { return }
        stop()
        decoder = try VideoDecoder(format: format)
    }

    /// Returns at once. `decoded` runs on VideoToolbox's thread, with the number to ask `isCurrent` about.
    func decode(_ bytes: [UInt8], decoded: @escaping @Sendable (CVPixelBuffer, Int) -> Void) throws {
        let unit = AccessUnit(annexB: bytes)
        guard let decoder, !unit.lengthPrefixed.isEmpty else { return }
        let mine = generation
        try decoder.decode(unit) { if let picture = $0 { decoded(picture, mine) } }
    }

    func isCurrent(_ generation: Int) -> Bool { generation == self.generation }

    mutating func stop() {
        decoder = nil
        generation += 1
    }
}
