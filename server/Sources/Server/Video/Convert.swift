import Accelerate
import CoreVideo

/// An emulator's RGB pictures in the encoder's own format. By hand, because VideoToolbox takes two to three times
/// as long for this format. One thread: vImage's own are shared with every other device.
final class Converter {
    private var buffer: CVPixelBuffer?
    private var argb: UnsafeMutableRawPointer?
    private var conversion = vImage_ARGBToYpCbCr()

    init() {
        // The decoder's side of it is BT.709 in video range, as VideoToolbox makes it for a simulator.
        var range = vImage_YpCbCrPixelRange(
            Yp_bias: 16, CbCr_bias: 128, YpRangeMax: 235, CbCrRangeMax: 240, YpMax: 235, YpMin: 16, CbCrMax: 240, CbCrMin: 16)
        vImageConvert_ARGBToYpCbCr_GenerateConversion(
            kvImage_ARGBToYpCbCrMatrix_ITU_R_709_2, &range, &conversion, kvImageARGB8888, kvImage420Yp8_CbCr8, 0)
    }

    deinit { argb?.deallocate() }

    /// `rgb` has `width * height * 3` bytes. What comes back is used again for the next picture. An odd last row or
    /// column is left out: colour is kept for two by two pixels.
    func convert(_ rgb: UnsafeRawPointer, width: Int, height: Int) -> CVPixelBuffer? {
        let (w, h) = (width & ~1, height & ~1)
        guard w > 0, h > 0 else { return nil }
        if buffer.map({ CVPixelBufferGetWidth($0) != w || CVPixelBufferGetHeight($0) != h }) ?? true { make(w, h) }
        guard let buffer, let argb, CVPixelBufferLockBaseAddress(buffer, []) == kCVReturnSuccess else { return nil }
        defer { CVPixelBufferUnlockBaseAddress(buffer, []) }
        func image(_ data: UnsafeMutableRawPointer?, _ w: Int, _ h: Int, _ row: Int) -> vImage_Buffer {
            vImage_Buffer(data: data, height: vImagePixelCount(h), width: vImagePixelCount(w), rowBytes: row)
        }
        func plane(_ i: Int, _ w: Int, _ h: Int) -> vImage_Buffer {
            image(CVPixelBufferGetBaseAddressOfPlane(buffer, i), w, h, CVPixelBufferGetBytesPerRowOfPlane(buffer, i))
        }
        var source = image(UnsafeMutableRawPointer(mutating: rgb), w, h, width * 3)
        var between = image(argb, w, h, w * 4)
        var luma = plane(0, w, h), chroma = plane(1, w / 2, h / 2)
        let flags = vImage_Flags(kvImageDoNotTile)
        guard vImageConvert_RGB888toARGB8888(&source, nil, 255, &between, false, flags) == kvImageNoError,
            vImageConvert_ARGB8888To420Yp8_CbCr8(&between, &luma, &chroma, &conversion, [0, 1, 2, 3], flags) == kvImageNoError
        else { return nil }
        return buffer
    }

    private func make(_ w: Int, _ h: Int) {
        argb?.deallocate()
        (argb, buffer) = (.allocate(byteCount: w * h * 4, alignment: 64), nil)
        let attributes = [kCVPixelBufferIOSurfacePropertiesKey: [:] as CFDictionary] as CFDictionary
        CVPixelBufferCreate(nil, w, h, kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange, attributes, &buffer)
        if let buffer {
            CVBufferSetAttachment(buffer, kCVImageBufferYCbCrMatrixKey, kCVImageBufferYCbCrMatrix_ITU_R_709_2, .shouldPropagate)
        }
    }
}
