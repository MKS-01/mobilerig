import Foundation
import Testing

@testable import Server

private let start = Data([0, 0, 0, 1])

struct StreamTests {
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
