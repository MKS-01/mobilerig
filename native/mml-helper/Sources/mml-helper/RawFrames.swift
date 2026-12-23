import CoreVideo
import Foundation

/// Raw RGB pictures on stdin to H.264 on stdout, until stdin closes: how an emulator's screen is
/// encoded. Each picture is its width and height, 4 bytes each and big endian, then its pixels.
enum RawFrames {
    /// Far past any screen: a bigger side means the input is not what it should be.
    private static let maxSide = 8192

    static func run(box: Int, bitrate: Int) -> Never {
        writeAll(Data([0x68, 0x32, 0x36, 0x34]))  // "h264"
        let encoder = Encoder(box: box, bitrate: bitrate) { writeAll($0.framed) }
        var picture: CVPixelBuffer?
        var head = [UInt8](repeating: 0, count: 8)
        while head.withUnsafeMutableBytes({ read($0.baseAddress!, $0.count) }) {
            let side = { (at: Int) in head[at..<at + 4].reduce(0) { $0 << 8 | Int($1) } }
            let (width, height) = (side(0), side(4))
            guard (2...maxSide).contains(width), (2...maxSide).contains(height) else {
                die("a picture of an impossible size")
            }
            if picture.map({ CVPixelBufferGetWidth($0) != width || CVPixelBufferGetHeight($0) != height }) ?? true {
                picture = buffer(width, height)
            }
            guard let picture else { die("no memory for a picture") }
            guard fill(picture, width: width, height: height) else { break }
            autoreleasepool {
                encoder.encode(picture, quarterTurns: 0)
                // One picture at a time: a reader that falls behind holds up the next one, so none pile up.
                encoder.drain()
            }
        }
        exit(0)  // mmld closed the session, or went away
    }

    /// Fills all of `into` from stdin; false once there is no more.
    private static func read(_ into: UnsafeMutableRawPointer, _ count: Int) -> Bool {
        var at = 0
        while at < count {
            let n = Foundation.read(STDIN_FILENO, into + at, count - at)
            if n < 0 && errno == EINTR { continue }
            if n <= 0 { return false }
            at += n
        }
        return true
    }

    /// Row by row: a buffer's rows may be padded, the input's never are.
    private static func fill(_ picture: CVPixelBuffer, width: Int, height: Int) -> Bool {
        CVPixelBufferLockBaseAddress(picture, [])
        defer { CVPixelBufferUnlockBaseAddress(picture, []) }
        guard let base = CVPixelBufferGetBaseAddress(picture) else { return false }
        let stride = CVPixelBufferGetBytesPerRow(picture)
        return (0..<height).allSatisfy { read(base + $0 * stride, width * 3) }
    }

    private static func buffer(_ width: Int, _ height: Int) -> CVPixelBuffer? {
        var made: CVPixelBuffer?
        let attributes = [kCVPixelBufferIOSurfacePropertiesKey: [:] as CFDictionary] as CFDictionary
        CVPixelBufferCreate(nil, width, height, kCVPixelFormatType_24RGB, attributes, &made)
        return made
    }
}
