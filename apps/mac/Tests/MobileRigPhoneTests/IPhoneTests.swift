import AVFoundation
import Foundation
import MobileRigStream
import Testing

@testable import MobileRigPhone

/// A 64×128 grey picture from x264: SPS and PPS, then one key frame.
private let config = [UInt8](Data(base64Encoded: "AAAAAWdCwArZBBGwEQAAAwABAAADADIPEiZIAAAAAWjLg8sg")!)
private let picture = [UInt8](Data(base64Encoded: "AAAAAWWIhAryYoABeTk5OuuuuuuuuuuuuuuuuuuuuuuuuuuuvA==")!)

private func number(_ n: Int) -> [UInt8] { [24, 16, 8, 0].map { UInt8(truncatingIfNeeded: n >> $0) } }
private func packet(_ flags: UInt8, _ payload: [UInt8]) -> [UInt8] { [flags, 0, 0, 0, 0, 0, 0, 0] + number(payload.count) + payload }

private func entry(_ id: String, reality: String, tunnel: String = "disconnected") -> String {
    """
    {"identifier":"\(id)","connectionProperties":{"pairingState":"paired","tunnelState":"\(tunnel)"},
     "deviceProperties":{"name":"Someone's iPhone","osVersionNumber":"27.0"},
     "hardwareProperties":{"reality":"\(reality)","platform":"iOS","marketingName":"iPhone 17"}}
    """
}

/// The whole path, against a stand-in `devicectl` and a stand-in `mobilerig-iphone`.
@Suite(.timeLimit(.minutes(1)))
struct IPhoneTests {
    @MainActor @Test func `an iPhone is listed, shown and touched, and a simulator build is refused`() async throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: "mobilerig-iphone-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        func tool(_ name: String, _ script: String) throws -> String {
            let path = folder.appending(path: name).path
            try "#!/bin/sh\n\(script)\n".write(toFile: path, atomically: true, encoding: .utf8)
            try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: path)
            return path
        }
        let id = "00000000-0000-0000-0000-0000000000A1"
        let listed = [entry(id, reality: "physical"), entry("00000000-0000-0000-0000-0000000000A2", reality: "simulated")]
        try #"{"result":{"devices":[\#(listed.joined(separator: ","))]}}"#
            .write(to: folder.appending(path: "list"), atomically: true, encoding: .utf8)
        let devicectl = try tool("devicectl", "echo \"$@\" >> '\(folder.path)/calls'; cat '\(folder.path)/list'")
        let stream = [UInt8](repeating: 0, count: 64) + Array("h264".utf8)
            + [0x80, 0, 0, 0] + number(64) + number(128) + packet(0x40, config) + packet(0x20, picture)
        try Data(stream).write(to: folder.appending(path: "stream"))
        // It stays up with its output open, as the real one does.
        let helper = try tool("mobilerig-iphone", "cat '\(folder.path)/stream'; exec cat 3>&1 > '\(folder.path)/commands'")

        let phones = try await Devicectl.iPhones(devicectl)
        let phone = try #require(phones.first)
        #expect(phones.count == 1 && phone.name == "iPhone 17" && phone.problem == nil && !phone.id.contains("A1"))

        let app = folder.appending(path: "A.app")
        try FileManager.default.createDirectory(at: app, withIntermediateDirectories: true)
        try PropertyListSerialization.data(fromPropertyList: ["CFBundleSupportedPlatforms": ["iPhoneSimulator"]], format: .xml, options: 0)
            .write(to: app.appending(path: "Info.plist"))
        #expect(try await !Devicectl.install(app, on: phone, tool: devicectl).ok)
        // A bundle id that would read as an option is not launched.
        try PropertyListSerialization.data(
            fromPropertyList: ["CFBundleSupportedPlatforms": ["iPhoneOS"], "CFBundleIdentifier": "--console"], format: .xml, options: 0
        ).write(to: app.appending(path: "Info.plist"))
        #expect(try await Devicectl.install(app, on: phone, tool: devicectl).text == "Installed A")
        let calls = try String(contentsOf: folder.appending(path: "calls"), encoding: .utf8)
        #expect(calls.contains("device install app") && !calls.contains("process launch"))

        let layer = AVSampleBufferDisplayLayer()
        nonisolated(unsafe) let renderer = layer.sampleBufferRenderer
        let engine = IPhoneEngine(id: phone.id, devicectl: devicectl, helper: helper, renderer: renderer)
        let running = Task { await engine.run() }
        for await snapshot in engine.snapshots where snapshot.status == .streaming { break }
        #expect(await engine.screenshot()?.width == 64)

        engine.send(.touch(x: 0.5, y: 0.25, down: true))
        engine.send(.key("GoHome"))
        let commands = folder.appending(path: "commands")
        while (try? String(contentsOf: commands, encoding: .utf8)) != "t d 0.5 0.25\nh\n" {
            try await Task.sleep(for: .milliseconds(20))
        }
        running.cancel()
        await running.value
    }
}
