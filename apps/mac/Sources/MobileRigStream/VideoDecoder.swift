import CoreMedia
import CoreVideo
import VideoToolbox

/// One VideoToolbox session: H.264 in, pictures out in the order they went in.
/// Used from one queue only (the engine's); a new picture size or profile needs a new one.
package final class VideoDecoder {
    package struct Failure: Error { let status: OSStatus }

    package let format: CMVideoFormatDescription
    private let session: VTDecompressionSession

    package init(format: CMVideoFormatDescription) throws {
        self.format = format
        var session: VTDecompressionSession?
        let status = VTDecompressionSessionCreate(
            allocator: nil,
            formatDescription: format,
            decoderSpecification: [
                kVTVideoDecoderSpecification_EnableHardwareAcceleratedVideoDecoder: true
            ] as CFDictionary,
            // The decoder's own format, in an IOSurface: the window server shows it with no copy.
            imageBufferAttributes: [
                kCVPixelBufferPixelFormatTypeKey: kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange,
                kCVPixelBufferIOSurfacePropertiesKey: [:] as CFDictionary,
            ] as CFDictionary,
            outputCallback: nil,
            decompressionSessionOut: &session
        )
        guard status == noErr, let session else { throw Failure(status: status) }
        VTSessionSetProperty(session, key: kVTDecompressionPropertyKey_RealTime, value: kCFBooleanTrue)
        self.session = session
    }

    deinit { VTDecompressionSessionInvalidate(session) }

    package static func format(sps: Data, pps: Data) -> CMVideoFormatDescription? {
        try? CMVideoFormatDescription(h264ParameterSets: [sps, pps], nalUnitHeaderLength: 4)
    }

    /// Returns at once; `output` runs later on VideoToolbox's thread, with nil if decoding failed.
    package func decode(_ unit: AccessUnit, output: @escaping @Sendable (CVPixelBuffer?) -> Void) throws {
        let block = try CMBlockBuffer(length: unit.lengthPrefixed.count)
        try unit.lengthPrefixed.withUnsafeBytes { try block.replaceDataBytes(with: $0) }
        let sample = try CMSampleBuffer(
            dataBuffer: block, formatDescription: format, numSamples: 1,
            sampleTimings: [], sampleSizes: [unit.lengthPrefixed.count]
        )
        let status = VTDecompressionSessionDecodeFrame(
            session, sampleBuffer: sample, flags: [._EnableAsynchronousDecompression], infoFlagsOut: nil
        ) { status, _, picture, _, _ in
            output(status == noErr ? picture : nil)
        }
        guard status == noErr else { throw Failure(status: status) }
    }
}
