import Foundation
import Testing

@testable import Server

private let start = Data([0, 0, 0, 1])

/// scrcpy's 12-byte header: flags in the top byte, then the size.
private func packet(_ flags: UInt8, _ payload: Data) -> Data {
    var out = Data([flags, 0, 0, 0, 0, 0, 0, 0])
    withUnsafeBytes(of: UInt32(payload.count).bigEndian) { out.append(contentsOf: $0) }
    return out + payload
}

struct StreamTests {
    @Test func `packets become frames, parameter sets only on key frames, in any chunking`() throws {
        let config = start + Data([0x68, 0xCE])
        let stream = Data("h264".utf8) + packet(0x40, config) + packet(0x20, Data([9])) + packet(0, Data([8]))
        var parser = PacketParser()
        var frames: [EncodedFrame] = []
        for byte in stream { frames += try parser.push(Data([byte])) }
        #expect(frames.map(\.key) == [true, false])
        #expect(frames[0].annexB == config + Data([9]) && frames[1].annexB == Data([8]))
        var other = PacketParser()
        #expect(throws: PacketParser.Broken.self) { try other.push(Data("h265".utf8)) }
        var huge = PacketParser()
        #expect(throws: PacketParser.Broken.self) { try huge.push(Data("h264".utf8) + Data([0, 0, 0, 0, 0, 0, 0, 0, 0xFF, 0, 0, 0])) }
    }

    @Test func `the SPS gains a no-reordering VUI, and any other is left alone`() {
        // Baseline 1280x720 as VideoToolbox writes it: no VUI.
        let sps = Data([0x27, 0x42, 0x00, 0x1F, 0xAB, 0x40, 0x50, 0x05, 0xB8])
        let rewritten = withLowLatencyVUI(sps)
        #expect(rewritten.count > sps.count && rewritten.prefix(4) == sps.prefix(4))
        #expect(withLowLatencyVUI(rewritten) == rewritten)
        let high = Data([0x27, 100, 0, 31, 0xAC])
        #expect(withLowLatencyVUI(high) == high)
        let tricky: [UInt8] = [0, 0, 0, 0, 0, 1, 2]
        #expect(unescapeRBSP(escapeRBSP(tricky)) == tricky)
        #expect(nalUnits(start + Data([1, 2]) + Data([0, 0, 1, 3])) == [Data([1, 2]), Data([3])])
    }

    @Test func `messages keep to the wire's shapes and limits`() {
        let message = videoMessage(key: true, captureUs: 0x0102, data: Data([7]))
        #expect([UInt8](message) == [1, 1, 0, 0, 0, 0, 0, 0, 1, 2, 7])
        let lines = (0..<450).map { LogLine(t: $0, level: .I, tag: "t", pid: 1, msg: String(repeating: "\"", count: 1000)) }
        let batches = logBatches(lines)
        #expect(batches.count > 2 && batches.allSatisfy { $0.utf8.count <= Limits.controlMessageBytes })
        #expect(batches.allSatisfy { ((try? JSONSerialization.jsonObject(with: Data($0.utf8))) as? [String: Any])?["type"] as? String == "log" })
    }
}
