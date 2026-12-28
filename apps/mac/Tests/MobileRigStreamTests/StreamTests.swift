import AVFoundation
import Testing

@testable import MobileRigStream

@Test func `what the rig sends is read, and what breaks the limits is not`() async throws {
    do {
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
    do {
        // An agent gets more of a test device than of a real phone, and an emulator's kind is left out.
        func isVirtual(_ kind: String) throws -> Bool {
            let json = #"{"avd":"a","name":"A","platform":"android","state":"running","api":37\#(kind)}"#
            return try JSONDecoder().decode(RigDevice.self, from: Data(json.utf8)).isVirtual
        }
        #expect(try isVirtual("") && isVirtual(#","kind":"simulator""#))
        #expect(try !isVirtual(#","kind":"usb""#) && !RigDevice(phone: "wifi-0", name: "A", api: 37).isVirtual)
        #expect(!RigDevice(iPhone: "iphone-0", name: "A", os: nil).isVirtual)
        #expect(throws: DecodingError.self) { try isVirtual(#","kind":"other""#) }
    }
    do {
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
}

/// A screen that changes with every look, and can be turned or go away.
private actor FakeScreen {
    private var size: (Int, Int)? = (590, 1281)
    func turn() { size = (1281, 590) }
    func close() { size = nil }
    func still() -> Still? {
        guard let size else { return nil }
        var buffer: CVPixelBuffer?
        CVPixelBufferCreate(nil, size.0, size.1, kCVPixelFormatType_32BGRA, [kCVPixelBufferIOSurfacePropertiesKey: [:]] as CFDictionary, &buffer)
        return buffer.map(Still.init)
    }
}

@Test(.timeLimit(.minutes(1))) func `a clip plays back, and ends at its limit, on a turn or without a picture`() async throws {
    let folder = FileManager.default.temporaryDirectory.appending(path: "mobilerig-clip-\(UInt32.random(in: 0 ... .max))")
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: folder) }

    let screen = FakeScreen()
    let limited = ClipRecorder(to: folder.appending(path: "limit.mp4"), seconds: 1) { await screen.still() }
    let clip = try #require(await limited.ended())
    #expect(clip.seconds >= 1 && clip.seconds < 3 && !clip.isCutByTurn)
    let asset = AVURLAsset(url: clip.file)
    let track = try #require(await asset.loadTracks(withMediaType: .video).first)
    // H.264 takes even sides only.
    #expect(try await track.load(.naturalSize) == CGSize(width: 590, height: 1280))
    #expect(abs(try await asset.load(.duration).seconds - clip.seconds) < 0.2)

    let turned = ClipRecorder(to: folder.appending(path: "turn.mp4"), seconds: 30) { await screen.still() }
    try await Task.sleep(for: .milliseconds(300))
    await screen.turn()
    #expect(await turned.ended()?.isCutByTurn == true)

    let stopped = ClipRecorder(to: folder.appending(path: "stop.mp4"), seconds: 30) { await screen.still() }
    try await Task.sleep(for: .milliseconds(300))
    #expect(await stopped.stop() != nil)

    await screen.close()
    let nothing = folder.appending(path: "nothing.mp4")
    #expect(await ClipRecorder(to: nothing, seconds: 30) { await screen.still() }.ended() == nil)
    #expect(!FileManager.default.fileExists(atPath: nothing.path))
}
