import CoreMedia
import CoreVideo
import Foundation
import IOSurface
import VideoToolbox

/// Screen surfaces to H.264, scaled and turned upright on the media engine. Frames are
/// encoded as they come and never queued: a busy encoder skips to the newest picture.
final class Encoder {
    private static let format = kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange
    private let box: Int
    private var bitrate: Int
    private var hasRegularKeys = true
    private var wantsKey = false
    private let emit: (Packet) -> Void

    private var session: VTCompressionSession?
    private var transfer: VTPixelTransferSession?
    private var rotation: VTPixelRotationSession?
    private var scaled: CVPixelBufferPool?
    private var turned: CVPixelBufferPool?
    private var shape: Shape?
    private var sentConfig = false
    /// Why there is no picture, once the encoder could not start.
    private(set) var failure: String?

    struct Shape: Equatable {
        var width: Int
        var height: Int
        var quarterTurns: Int
    }

    enum Packet {
        case session(width: Int, height: Int)
        case config(Data)
        case frame(Data, key: Bool)
    }

    init(box: Int, bitrate: Int, emit: @escaping (Packet) -> Void) {
        self.box = box
        self.bitrate = bitrate
        self.emit = emit
    }

    /// For the pictures from here on. Called where `encode` is.
    func tune(_ tuning: Tuning, key: Bool) {
        if key { wantsKey = true }
        if tuning.hasRegularKeys != hasRegularKeys {
            // VideoToolbox takes this only at the start: set later it says yes and goes on as before.
            hasRegularKeys = tuning.hasRegularKeys
            shape = nil
        }
        guard tuning.bitrate != bitrate else { return }
        bitrate = tuning.bitrate
        if let session { VTSessionSetProperty(session, key: kVTCompressionPropertyKey_AverageBitRate, value: bitrate as CFNumber) }
    }

    /// `quarterTurns` clockwise, applied so the picture is upright. A picture in the encoder's own format, as
    /// `Converter` makes, is taken as it is: it must not change until `drain` returns.
    func encode(_ source: CVPixelBuffer, quarterTurns: Int) {
        let w = CVPixelBufferGetWidth(source)
        let h = CVPixelBufferGetHeight(source)
        let want = Shape(width: w, height: h, quarterTurns: quarterTurns)
        if want != shape { rebuild(want) }
        guard let session, let transfer, let scaled else { return }

        var picture = source
        if !isReady(source) {
            // Copy first: the simulator keeps drawing into its surface while we encode.
            guard let copy = buffer(from: scaled),
                VTPixelTransferSessionTransferImage(transfer, from: source, to: copy) == noErr
            else { return }
            picture = copy
        }
        if let rotation, let turned {
            guard let out = buffer(from: turned),
                VTPixelRotationSessionRotateImage(rotation, picture, out) == noErr
            else { return }
            picture = out
        }
        let now = CMClockGetTime(CMClockGetHostTimeClock())
        VTCompressionSessionEncodeFrame(
            session, imageBuffer: picture, presentationTimeStamp: now, duration: .invalid,
            frameProperties: wantsKey ? [kVTEncodeFrameOptionKey_ForceKeyFrame: true] as CFDictionary : nil, infoFlagsOut: nil
        ) { [weak self] status, _, sample in
            guard status == noErr, let sample else { return }
            self?.output(sample)
        }
        wantsKey = false
    }

    private func isReady(_ source: CVPixelBuffer) -> Bool {
        let (w, h) = (CVPixelBufferGetWidth(source), CVPixelBufferGetHeight(source))
        return CVPixelBufferGetPixelFormatType(source) == Self.format && max(w, h) <= box && w % 2 == 0 && h % 2 == 0
    }

    /// Waits until every picture given so far has come out.
    func drain() {
        if let session { VTCompressionSessionCompleteFrames(session, untilPresentationTimeStamp: .invalid) }
    }

    private func rebuild(_ want: Shape) {
        if let session { VTCompressionSessionInvalidate(session) }
        session = nil
        rotation = nil
        turned = nil
        shape = want
        sentConfig = false

        let scale = min(1, Double(box) / Double(max(want.width, want.height)))
        let even = { (n: Int) in max(2, Int((Double(n) * scale / 2).rounded()) * 2) }
        let w = even(want.width)
        let h = even(want.height)
        let sideways = want.quarterTurns % 2 == 1
        let outW = sideways ? h : w
        let outH = sideways ? w : h

        VTPixelTransferSessionCreate(allocator: nil, pixelTransferSessionOut: &transfer)
        if let transfer {
            VTSessionSetProperty(
                transfer, key: kVTPixelTransferPropertyKey_DestinationYCbCrMatrix,
                value: kCVImageBufferYCbCrMatrix_ITU_R_709_2)
        }
        scaled = pool(w, h)
        if want.quarterTurns != 0 {
            VTPixelRotationSessionCreate(nil, &rotation)
            let turn = [
                kVTRotation_0, kVTRotation_CW90, kVTRotation_180, kVTRotation_CCW90,
            ][want.quarterTurns % 4]
            if let rotation {
                VTSessionSetProperty(
                    rotation, key: kVTPixelRotationPropertyKey_Rotation, value: turn)
            }
            turned = pool(outW, outH)
        }

        var made: VTCompressionSession?
        let spec = [
            kVTVideoEncoderSpecification_RequireHardwareAcceleratedVideoEncoder: true
        ] as CFDictionary
        let status = VTCompressionSessionCreate(
            allocator: nil, width: Int32(outW), height: Int32(outH),
            codecType: kCMVideoCodecType_H264, encoderSpecification: spec,
            imageBufferAttributes: nil, compressedDataAllocator: nil, outputCallback: nil,
            refcon: nil, compressionSessionOut: &made)
        guard status == noErr, let made else {
            failure = "the video encoder did not start (\(status))"
            return
        }
        let props: [CFString: Any] = [
            // On, the first picture after a quiet moment takes twice as long: the encoder paces itself to the frame rate.
            kVTCompressionPropertyKey_RealTime: false,
            kVTCompressionPropertyKey_PrioritizeEncodingSpeedOverQuality: true,
            kVTCompressionPropertyKey_AllowFrameReordering: false,
            kVTCompressionPropertyKey_ProfileLevel: kVTProfileLevel_H264_ConstrainedBaseline_AutoLevel,
            kVTCompressionPropertyKey_MaxKeyFrameInterval: hasRegularKeys ? 60 : 1_000_000,
            // A still screen sends few frames, so time must bound the wait for a key frame too.
            kVTCompressionPropertyKey_MaxKeyFrameIntervalDuration: hasRegularKeys ? 5 : 0,
            kVTCompressionPropertyKey_AverageBitRate: bitrate,
            kVTCompressionPropertyKey_ExpectedFrameRate: 60,
        ]
        for (key, value) in props {
            VTSessionSetProperty(made, key: key, value: value as CFTypeRef)
        }
        VTCompressionSessionPrepareToEncodeFrames(made)
        session = made
        emit(.session(width: outW, height: outH))
    }

    private func output(_ sample: CMSampleBuffer) {
        guard let block = CMSampleBufferGetDataBuffer(sample) else { return }
        let attachments =
            CMSampleBufferGetSampleAttachmentsArray(sample, createIfNecessary: false)
            as? [[CFString: Any]]
        let key = !(attachments?.first?[kCMSampleAttachmentKey_NotSync] as? Bool ?? false)
        if key, !sentConfig, let format = CMSampleBufferGetFormatDescription(sample) {
            emit(.config(parameterSets(format)))
            sentConfig = true
        }
        var bytes = Data(count: CMBlockBufferGetDataLength(block))
        bytes.withUnsafeMutableBytes { raw in
            guard let base = raw.baseAddress else { return }
            CMBlockBufferCopyDataBytes(
                block, atOffset: 0, dataLength: raw.count, destination: base)
            // AVCC lengths become Annex-B start codes; both are four bytes, so in place.
            var at = 0
            while at + 4 <= raw.count {
                let size = Int(
                    UInt32(bigEndian: raw.loadUnaligned(fromByteOffset: at, as: UInt32.self)))
                raw.storeBytes(of: UInt32(1).bigEndian, toByteOffset: at, as: UInt32.self)
                at += 4 + size
            }
        }
        emit(.frame(bytes, key: key))
    }

    private func parameterSets(_ format: CMFormatDescription) -> Data {
        var out = Data()
        for i in 0..<2 {
            var p: UnsafePointer<UInt8>?
            var size = 0
            guard
                CMVideoFormatDescriptionGetH264ParameterSetAtIndex(
                    format, parameterSetIndex: i, parameterSetPointerOut: &p,
                    parameterSetSizeOut: &size, parameterSetCountOut: nil,
                    nalUnitHeaderLengthOut: nil) == noErr, let p
            else { continue }
            out.append(contentsOf: [0, 0, 0, 1])
            out.append(p, count: size)
        }
        return out
    }

    private func pool(_ w: Int, _ h: Int) -> CVPixelBufferPool? {
        let attrs = [
            kCVPixelBufferPixelFormatTypeKey: Self.format,
            kCVPixelBufferWidthKey: w,
            kCVPixelBufferHeightKey: h,
            kCVPixelBufferIOSurfacePropertiesKey: [:] as CFDictionary,
        ] as CFDictionary
        var pool: CVPixelBufferPool?
        CVPixelBufferPoolCreate(nil, nil, attrs, &pool)
        return pool
    }

    private func buffer(from pool: CVPixelBufferPool) -> CVPixelBuffer? {
        var b: CVPixelBuffer?
        CVPixelBufferPoolCreatePixelBuffer(nil, pool, &b)
        return b
    }
}

extension Encoder.Packet {
    /// As a phone sends it, so mobilerigd reads both with one parser.
    var framed: Data {
        switch self {
        case .session(let w, let h):
            var size = Data()
            for side in [w, h] { withUnsafeBytes(of: UInt32(side).bigEndian) { size.append(contentsOf: $0) } }
            return VideoKind.size.message(size)
        case .config(let data): return VideoKind.config.message(data)
        case .frame(let data, let key): return (key ? VideoKind.key : .picture).message(data)
        }
    }
}
