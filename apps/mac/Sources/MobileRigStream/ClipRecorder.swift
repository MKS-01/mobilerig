import AVFoundation

/// One decoded picture on its way to a recording. Nobody writes to it once it is decoded.
public struct Still: @unchecked Sendable {
    let buffer: CVPixelBuffer

    package init(_ buffer: CVPixelBuffer) { self.buffer = buffer }
}

/// A short clip of a device's screen, as an .mp4. It asks for the picture on screen instead of sitting in
/// the stream's path, so recording holds up no picture and costs nothing when off.
public final class ClipRecorder: Sendable {
    public static let longest = 60

    public struct Clip: Sendable, Equatable {
        public let file: URL
        public let seconds: Double
        /// The device was turned or folded, and a clip has one shape.
        public let isCutByTurn: Bool
    }

    private let work: Task<Clip?, Never>

    /// Records until `stop`, until `seconds` are over, or until there is no picture to ask for.
    public init(to file: URL, seconds: Int, picture: @escaping @Sendable () async -> Still?) {
        let limit = Duration.seconds(min(seconds, Self.longest))
        work = Task.detached { await Self.record(to: file, limit: limit, picture: picture) }
    }

    /// Ends it if it still runs. Nil when nothing could be recorded.
    public func stop() async -> Clip? {
        work.cancel()
        return await work.value
    }

    /// The clip, once it has ended by itself or was stopped.
    public func ended() async -> Clip? { await work.value }

    private static func record(to file: URL, limit: Duration, picture: @Sendable () async -> Still?) async -> Clip? {
        guard let first = await picture(), let writer = try? AVAssetWriter(outputURL: file, fileType: .mp4) else { return nil }
        let size = first.buffer.pixelSize
        let scale = min(1, 1920 / max(size.width, size.height, 1))
        // H.264 takes even sides only.
        func side(_ length: CGFloat) -> Int { max(2, Int(length * scale) / 2 * 2) }
        let input = AVAssetWriterInput(mediaType: .video, outputSettings: [
            AVVideoCodecKey: AVVideoCodecType.h264, AVVideoWidthKey: side(size.width), AVVideoHeightKey: side(size.height),
            AVVideoCompressionPropertiesKey: [AVVideoAverageBitRateKey: 8_000_000],
        ])
        input.expectsMediaDataInRealTime = true
        let pictures = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: input, sourcePixelBufferAttributes: nil)
        guard writer.canAdd(input) else { return nil }
        writer.add(input)
        guard writer.startWriting() else { return nil }
        writer.startSession(atSourceTime: .zero)

        let clock = ContinuousClock()
        let start = clock.now
        func elapsed() -> CMTime { CMTime(seconds: (clock.now - start) / .seconds(1), preferredTimescale: 600) }
        var last: CVPixelBuffer?
        var isCutByTurn = false
        while !Task.isCancelled, clock.now - start < limit, writer.status == .writing, let still = await picture() {
            guard still.buffer.pixelSize == size else {
                isCutByTurn = true
                break
            }
            // A still screen adds nothing: the picture before it is shown until the next one.
            if still.buffer !== last, input.isReadyForMoreMediaData,
                pictures.append(still.buffer, withPresentationTime: last == nil ? .zero : elapsed()) {
                last = still.buffer
            }
            try? await Task.sleep(for: .milliseconds(33))
        }
        let end = elapsed()
        if writer.status == .writing {
            input.markAsFinished()
            writer.endSession(atSourceTime: end)
            await writer.finishWriting()
        }
        guard writer.status == .completed, last != nil else {
            try? FileManager.default.removeItem(at: file)
            return nil
        }
        return Clip(file: file, seconds: end.seconds, isCutByTurn: isCutByTurn)
    }
}
