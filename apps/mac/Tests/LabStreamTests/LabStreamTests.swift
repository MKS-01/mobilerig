import CoreGraphics
import Foundation
import Testing

@testable import LabStream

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

@Test func `a click maps onto the picture, not the black around it`() throws {
    let picture = CGSize(width: 720, height: 1600)
    // 40 pt of black on each side: the picture is 360 x 800.
    let bounds = CGRect(x: 0, y: 0, width: 440, height: 800)
    func at(_ x: Double, _ y: Double) throws -> CGPoint {
        try #require(ScreenGeometry.fraction(of: CGPoint(x: x, y: y), picture: picture, in: bounds))
    }
    #expect(try at(40, 0) == CGPoint(x: 0, y: 0))
    #expect(try at(130, 200) == CGPoint(x: 0.25, y: 0.25))
    #expect(try at(10, 900) == CGPoint(x: 0, y: 1)) // a drag that left the picture stays on its edge
    #expect(ScreenGeometry.fraction(of: .zero, picture: .zero, in: bounds) == nil)
}

@Test func `a foldable says how it folds, and is folded by the wire's names`() throws {
    let list = #"{"devices":[{"avd":"f","name":"Fold","platform":"android","state":"off","postures":["closed","half","open"]}],"active":null}"#
    let device = try #require(try JSONDecoder().decode(RigDeviceList.self, from: Data(list.utf8)).devices.first)
    #expect(device.postures == [.closed, .half, .open])
    let sent = try JSONSerialization.jsonObject(with: Data(ControlMessage.posture(.half).json.utf8)) as? [String: String]
    #expect(sent == ["type": "posture", "to": "half"])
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

@Test func `keys go by their web names, and only ones the rig accepts`() {
    #expect(DeviceKey.name(keyCode: 36, characters: "\r") == "Enter")
    #expect(DeviceKey.name(keyCode: 0, characters: "A") == "A")
    #expect(DeviceKey.name(keyCode: 0, characters: "é") == nil)
    #expect(DeviceKey.name(keyCode: 122, characters: "\u{F704}") == nil) // F1
}
