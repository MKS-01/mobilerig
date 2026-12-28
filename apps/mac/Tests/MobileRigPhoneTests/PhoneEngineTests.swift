import AVFoundation
import Foundation
import MobileRigShared
import MobileRigStream
import Network
import Testing

@testable import MobileRigPhone

/// A 64×128 grey picture from x264: SPS and PPS, then one key frame.
private let config = [UInt8](Data(base64Encoded: "AAAAAWdCwArZBBGwEQAAAwABAAADADIPEiZIAAAAAWjLg8sg")!)
private let picture = [UInt8](Data(base64Encoded: "AAAAAWWIhAryYoABeTk5OuuuuuuuuuuuuuuuuuuuuuuuuuuuvA==")!)

private func number(_ n: Int) -> [UInt8] { [24, 16, 8, 0].map { UInt8(truncatingIfNeeded: n >> $0) } }
private func message(_ kind: UInt8, _ payload: [UInt8]) -> [UInt8] { [kind] + number(payload.count) + payload }
/// What the program on the phone says first.
private let opening = Array("MRV1".utf8) + message(1, number(64) + number(128)) + message(2, config) + message(3, picture)

/// The whole path, against a stand-in `adb` and a stand-in program.
@Suite(.timeLimit(.minutes(1)))
struct PhoneEngineTests {
    @MainActor @Test func `a phone's picture, touches and logs cross, and a bad stream is refused`() async throws {
    /// On the main actor, where a layer hands out its renderer, as in the app.
        do {
            let server = try await FakeProgram.start()
            defer { server.stop() }
            let folder = FileManager.default.temporaryDirectory.appending(path: "mobilerig-phone-\(UUID().uuidString)")
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            let adb = folder.appending(path: "adb").path
            try """
                #!/bin/sh
                case "$1 $3 $4" in
                  disconnect*) echo "$2" >> '\(folder.path)/disconnected' ;;
                  devices*) printf 'List of devices attached\\nadb-SERIAL-x._adb-tls-connect._tcp\\tdevice\\n' ;;
                  *"shell getprop"*) printf 'Pixel 8\\n35\\n' ;;
                  *"shell CLASSPATH"*) exec sleep 2 ;;
                  *"shell monkey"*) ;;
                  *"shell settings"*) echo "$4" >> '\(folder.path)/settings' ;;
                  *"forward --remove"*) echo "$5" >> '\(folder.path)/removed' ;;
                  *"forward tcp:0"*) echo \(server.port) ;;
                  *"logcat"*) echo "$7" > '\(folder.path)/logged'; printf '  1700000000.250  12  13 W Tag     : hello\\r\\n'; exec sleep 30 ;;
                  *"install"*) echo 'Failure [INSTALL_FAILED_OLDER_SDK: adb-SERIAL-x]'; exit 1 ;;
                esac
                """.write(toFile: adb, atomically: true, encoding: .utf8)
            try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: adb)

            let phone = try #require(try await Adb.phones(adb).first)
            #expect(phone.name == "Pixel 8" && phone.api == 35 && !phone.id.contains("SERIAL"))
            let installed = try await Adb.install(folder.appending(path: "a.apk"), on: phone, adb: adb)
            #expect(!installed.ok && installed.text == "Install failed: INSTALL_FAILED_OLDER_SDK")

            await Adb.disconnect(phone, adb: adb)
            #expect(try String(contentsOf: folder.appending(path: "disconnected"), encoding: .utf8).hasPrefix("adb-SERIAL-x."))

            // A package name ends up in the phone's shell: anything else stays here.
            #expect(await !Adb.open("a.b; reboot", on: phone, adb: adb))
            #expect(await Adb.open("com.example.app", on: phone, adb: adb))

            let layer = AVSampleBufferDisplayLayer()
            nonisolated(unsafe) let renderer = layer.sampleBufferRenderer
            let engine = PhoneEngine(id: phone.id, adb: adb, renderer: renderer) { URL(filePath: "/dev/null") }
            let running = Task { await engine.run() }
            defer { running.cancel() }
            for await snapshot in engine.snapshots where snapshot.status == .streaming {
                #expect(snapshot.pictureSize == CGSize(width: 64, height: 128))
                break
            }
            #expect(await engine.screenshot()?.height == 128)
            // Not read until someone asks.
            #expect(!FileManager.default.fileExists(atPath: folder.appending(path: "logged").path))
            engine.want(logs: true)
            for await event in engine.logs {
                if case .lines(let lines) = event {
                    #expect(lines.map(\.msg) == ["hello"] && lines.first?.level == .warning)
                    #expect(try String(contentsOf: folder.appending(path: "logged"), encoding: .utf8) == "500\n")
                    break
                }
            }
            engine.send(.touch(x: 0, y: 0, down: true))
            engine.send(.touch(x: 1, y: 1, down: false))
            engine.send(.key("GoBack"))
            // The picture is answered first, then what the hand did.
            let expected = PhoneMessage.gotPicture + PhoneMessage.touch(.down, x: 0, y: 0)
                + PhoneMessage.touch(.up, x: 1, y: 1)
                + PhoneMessage.key(down: true, 4) + PhoneMessage.key(down: false, 4)
            var sent = Data()
            for await piece in server.heard {
                sent += piece
                if sent.count >= expected.count { break }
            }
            #expect(sent == expected && [UInt8](expected) == [4, 1, 0, 0, 0, 0, 0, 0, 1, 2, 0, 255, 255, 255, 255, 2, 1, 0, 4, 2, 0, 0, 4])
            engine.send(.rotate(.landscape))
            for await snapshot in engine.snapshots where snapshot.notice != nil { break }
            #expect(try String(contentsOf: folder.appending(path: "settings"), encoding: .utf8).hasSuffix("user_rotation 1\n"))
            // What quitting does.
            await PhoneCleanup.runAll()
            #expect(try String(contentsOf: folder.appending(path: "removed"), encoding: .utf8) == "tcp:\(server.port)\n")
        }
        do {
            var video = PhoneVideo()
            var items: [PhoneVideo.Item] = []
            for byte in opening { items += try video.push(Data([byte])) }
            #expect(items == [.size(width: 64, height: 128), .config(config), .frame(picture)])
            #expect(throws: PhoneVideo.Bad.self) { try video.push(Data([4] + number(PhoneVideo.maxPacket + 1))) }
            var other = PhoneVideo()
            #expect(throws: PhoneVideo.Bad.self) { try other.push(Data("h264".utf8)) }
        }
    }
}

/// Loopback only: each connection gets the picture, and is heard.
private struct FakeProgram {
    let port: UInt16
    let heard: AsyncStream<Data>
    let stop: @Sendable () -> Void

    static func start() async throws -> FakeProgram {
        let parameters = NWParameters.tcp
        parameters.requiredInterfaceType = .loopback
        let listener = try NWListener(using: parameters)
        let (heard, hear) = AsyncStream<Data>.makeStream()
        let (connections, accept) = AsyncStream<NWConnection>.makeStream()
        listener.newConnectionHandler = { accept.yield($0) }
        let serving = Task {
            var held: [NWConnection] = []
            for await connection in connections {
                connection.start(queue: .global())
                held.append(connection)
                connection.send(content: Data(opening), completion: .contentProcessed { _ in })
                @Sendable func listen() {
                    connection.receive(minimumIncompleteLength: 1, maximumLength: 4096) { data, _, done, error in
                        if let data { hear.yield(data) }
                        if !done, error == nil { listen() }
                    }
                }
                listen()
            }
        }
        let port = await withCheckedContinuation { ready in
            listener.stateUpdateHandler = { if case .ready = $0 { ready.resume(returning: listener.port!.rawValue) } }
            listener.start(queue: .global())
        }
        return FakeProgram(port: port, heard: heard) {
            serving.cancel()
            listener.cancel()
        }
    }
}
