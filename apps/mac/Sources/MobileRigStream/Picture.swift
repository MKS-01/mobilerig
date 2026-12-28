import AVFoundation
import VideoToolbox

// What every stream does with a picture once it is decoded.

extension CVPixelBuffer {
    package var pixelSize: CGSize { CGSize(width: CVPixelBufferGetWidth(self), height: CVPixelBufferGetHeight(self)) }

    /// Exactly as decoded, in the device's own pixels.
    package var image: CGImage? {
        var image: CGImage?
        VTCreateCGImageFromCVPixelBuffer(self, options: nil, imageOut: &image)
        return image
    }
}

extension AVSampleBufferVideoRenderer {
    /// Shows it now, in place of any still waiting. False when it can't be shown.
    package func show(_ picture: CVPixelBuffer) -> Bool {
        guard let format = try? CMVideoFormatDescription(imageBuffer: picture),
            let sample = try? CMSampleBuffer(
                imageBuffer: picture, formatDescription: format,
                sampleTiming: CMSampleTimingInfo(
                    duration: .invalid, presentationTimeStamp: .zero, decodeTimeStamp: .invalid)
            )
        else { return false }
        sample.sampleAttachments[0][.displayImmediately] = true
        if status == .failed || !isReadyForMoreMediaData { flush() }
        enqueue(sample)
        return true
    }
}
