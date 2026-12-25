import Foundation
import Testing

@testable import MobileRigStream

@Test func `a video message is split into parameter sets and length-prefixed units`() throws {
    let annexB: [UInt8] = [0, 0, 0, 1, 0x67, 1, 2, 0, 0, 0, 1, 0x68, 3, 0, 0, 1, 0x65, 0, 0, 3, 1, 9]
    let header: [UInt8] = [1, 1, 0, 0, 0, 0, 0, 0, 0, 7]
    let frame = try #require(VideoFrame(message: Data(header + annexB)))
    #expect(frame.isKey)
    let unit = AccessUnit(annexB: frame.annexB)
    #expect(unit.sps == Data([0x67, 1, 2]))
    #expect(unit.pps == Data([0x68, 3]))
    #expect(unit.lengthPrefixed == [0, 0, 0, 6, 0x65, 0, 0, 3, 1, 9])

    // An unknown kind, an unknown flag, nothing after the header, and more than the wire allows.
    #expect(VideoFrame(message: Data([2, 1] + header.dropFirst(2) + annexB)) == nil)
    #expect(VideoFrame(message: Data([1, 3] + header.dropFirst(2) + annexB)) == nil)
    #expect(VideoFrame(message: Data(header)) == nil)
    #expect(VideoFrame(message: Data(header) + Data(count: VideoFrame.maxBytes)) == nil)
}

@Test func `log lines are read as the rig sends them, and a batch past the wire's limits is not`() async throws {
    func batch(_ lines: Int, level: String = "W") -> String {
        let line = #"{"t":1766440445123,"level":"\#(level)","tag":"Player","pid":42,"msg":"Skipped 3 frames"}"#
        return LogEvent.start + #""lines":["# + Array(repeating: line, count: lines).joined(separator: ",") + "]}"
    }
    let line = try #require(await LogEvent.lines(in: batch(1)).first)
    #expect(line.level == .warning && line.level > .info && line.tag == "Player" && line.msg == "Skipped 3 frames")
    #expect(line.time.timeIntervalSince1970 == 1_766_440_445.123)
    #expect(await LogEvent.lines(in: batch(LogEvent.maxLines + 1)).isEmpty)
    #expect(await LogEvent.lines(in: batch(1, level: "X")).isEmpty)
}
