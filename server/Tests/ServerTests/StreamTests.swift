import CoreVideo
import Foundation
import Testing

@testable import Server

private let start = Data([0, 0, 0, 1])

struct StreamTests {
    @Test func `an emulator's picture keeps its colours, an odd edge left out, and comes out of the encoder`() throws {
        let (w, h) = (65, 49)
        // White, black, red and blue in 709 video range, as luma, blue and red difference. Green on the left shows a slanted picture.
        for (colour, want) in [([255, 255, 255], [235, 128, 128]), ([0, 0, 0], [16, 128, 128]), ([255, 0, 0], [63, 102, 240]), ([0, 0, 255], [32, 240, 118])] {
            let rgb = (0..<w * h * 3).map { UInt8($0 / 3 % w < 32 ? [0, 255, 0][$0 % 3] : colour[$0 % 3]) }
            let picture = try #require(rgb.withUnsafeBytes { Converter().convert($0.baseAddress!, width: w, height: h) })
            #expect(CVPixelBufferGetWidth(picture) == 64 && CVPixelBufferGetHeight(picture) == 48)
            CVPixelBufferLockBaseAddress(picture, .readOnly)
            defer { CVPixelBufferUnlockBaseAddress(picture, .readOnly) }
            func at(_ plane: Int, _ x: Int, _ y: Int) -> Int {
                let base = CVPixelBufferGetBaseAddressOfPlane(picture, plane)!.assumingMemoryBound(to: UInt8.self)
                return Int(base[y * CVPixelBufferGetBytesPerRowOfPlane(picture, plane) + x])
            }
            let got = [at(0, 63, 47), at(1, 62, 23), at(1, 63, 23), at(0, 0, 47)]
            #expect(zip(got, want + [173]).allSatisfy { abs($0 - $1) <= 1 }, "\(got), not \(want)")
        }
        let rgb = [UInt8](repeating: 90, count: 320 * 640 * 3)
        let picture = try #require(rgb.withUnsafeBytes { Converter().convert($0.baseAddress!, width: 320, height: 640) })
        var keys: [Bool] = []
        let encoder = Encoder(box: 1600, bitrate: 8_000_000) { if case .frame(_, let key) = $0 { keys.append(key) } }
        for _ in 0..<3 { encoder.encode(picture, quarterTurns: 0) }
        encoder.drain()
        #expect(keys == [true, false, false])
    }

    @Test func `a drag wakes the processor once, and a touch after a quiet moment again`() {
        let burst = Burst(), frame: UInt64 = 16_000_000
        #expect((1...60).filter { burst.start(at: $0 * frame) } == [1])
        #expect(burst.start(at: 61 * frame + Burst.quiet))
    }

    @Test func `the video stream and the messages keep to the wire, and a bad stream is refused`() throws {
        do {
            let config = start + Data([0x68, 0xCE])
            let stream = Data("MRV1".utf8) + Data([1, 0, 0, 0, 8, 0, 0, 0, 64, 0, 0, 0, 128]) + VideoKind.config.message(config)
                + VideoKind.key.message(Data([9])) + VideoKind.picture.message(Data([8]))
            var parser = PacketParser()
            var frames: [EncodedFrame] = []
            var sizes: [Int] = []
            parser.onSession = { sizes += [$0, $1] }
            for byte in stream { frames += try parser.push(Data([byte])) }
            #expect(frames.map(\.key) == [true, false] && sizes == [64, 128])
            #expect(frames[0].annexB == config + Data([9]) && frames[1].annexB == Data([8]))
            // Another start, an unknown message, an oversized one and a screen of no size.
            for bad in ["h264", "MRV1\u{9}\0\0\0\0", "MRV1\u{4}\u{7f}\0\0\0", "MRV1\u{1}\0\0\0\u{8}\0\0\0\0\0\0\0\0"] {
                var other = PacketParser()
                #expect(throws: PacketParser.Broken.self) { try other.push(Data(bad.utf8)) }
            }
        }
        do {
            let message = videoMessage(key: true, captureUs: 0x0102, data: Data([7]))
            #expect([UInt8](message) == [1, 1, 0, 0, 0, 0, 0, 0, 1, 2, 7])
            let lines = (0..<450).map { LogLine(t: $0, level: .I, tag: "t", pid: 1, msg: String(repeating: "\"", count: 1000)) }
            let batches = logBatches(lines)
            #expect(batches.count > 2 && batches.allSatisfy { $0.utf8.count <= Limits.controlMessageBytes })
            #expect(batches.allSatisfy { ((try? JSONSerialization.jsonObject(with: Data($0.utf8))) as? [String: Any])?["type"] as? String == "log" })
        }
    }
}
