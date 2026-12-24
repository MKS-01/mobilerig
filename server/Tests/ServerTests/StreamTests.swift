import Foundation
import Testing

@testable import Server

private let start = Data([0, 0, 0, 1])

struct StreamTests {
    @Test func `packets become frames, parameter sets only on key frames, in any chunking`() throws {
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

    @Test func `a late link gets fewer bits, then skips, and one late answer changes nothing`() {
        nonisolated(unsafe) var now = 0.0
        let pace = Pace { now }
        func picture(answeredAfter late: Double) {
            pace.sent()
            now += late
            pace.answered()
        }
        for _ in 0..<40 { picture(answeredAfter: 0.01) }
        picture(answeredAfter: 0.09)
        picture(answeredAfter: 0.01)
        #expect(pace.rate == Pace.most && !pace.isLate)
        for _ in 0..<8 { picture(answeredAfter: 0.08) }
        #expect(pace.rate < Pace.most)
        for _ in 0..<3 { pace.sent() }
        now += 0.2
        #expect(pace.isLate)
        for _ in 0..<3 { pace.answered() }
        #expect(!pace.isLate)
    }

    @Test func `on Wi-Fi a full link holds the picture back before it is made, and a Mac on the cable ends that`() throws {
        let rig = try TestRig()
        let sink = Sink()
        let viewer = rig.daemon.join(sink, by: "alpha", isWireless: true)
        func say(_ message: String) { rig.daemon.receive(Data(message.utf8), from: viewer) }
        say(#"{"type":"select","avd":"alpha"}"#)
        #expect(eventually { viewer.feed?.avd == "alpha" })
        let session = try #require(rig.rig.sessions["alpha"])
        var last: (tuning: Tuning, key: Bool)? { session.lock.withLock { session.tunings.last } }
        #expect(last?.tuning.hasRegularKeys == false && last?.key == true)

        for number in 0..<3 { session.frame?(frame(UInt8(number), key: number == 0)) }
        #expect(last?.tuning.isHeld == true)
        say(#"{"type":"seen"}"#)
        #expect(last?.tuning.isHeld == false)
        // Nothing but a key frame until the one it asked for.
        say(#"{"type":"refresh"}"#)
        session.frame?(frame(3))
        session.frame?(frame(4, key: true))
        #expect(sink.frames == [[1, 0], [0, 1], [0, 2], [1, 4]])

        let (_, wired) = rig.watch("alpha")
        #expect(wired.feed != nil && last?.tuning == Tuning() && last?.key == true)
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
