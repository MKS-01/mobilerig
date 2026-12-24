import CryptoKit
import Foundation
import MobileRigSetup
import Network
import Synchronization

/// scrcpy-server running on a phone, reached through an `adb forward` on this Mac's loopback.
struct ScrcpySession: Sendable {
    struct Failure: LocalizedError {
        let what: String
        var errorDescription: String? { what }
        init(_ what: String) { self.what = what }
    }

    let video: LocalSocket
    let control: LocalSocket
    /// What came with the first byte.
    let first: Data
    private let close: @Sendable () async -> Void

    func stop() async { await close() }

    private static let onPhone = "/data/local/tmp/mobilerig-scrcpy.jar"
    /// The picture is scaled to fit this box, as on the rig.
    private static let box = 1600

    /// The server file, fetched once and used only while its SHA-256 is the pinned one.
    static func jar(in folder: URL = .applicationSupportDirectory.appending(path: "MobileRig")) async throws -> URL {
        let file = folder.appending(path: "scrcpy-server-v\(RigSetup.scrcpy).jar")
        func isPinned(_ data: Data) -> Bool {
            SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined() == RigSetup.scrcpySum
        }
        if let data = try? Data(contentsOf: file), isPinned(data) { return file }
        guard let url = URL(string: RigSetup.scrcpyURL), let (data, _) = try? await URLSession.shared.data(from: url), isPinned(data)
        else { throw Failure("The screen helper (scrcpy-server) could not be downloaded. Check this Mac's internet connection.") }
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try data.write(to: file, options: .atomic)
        return file
    }

    /// Every value on this line is ours.
    static func command(scid: String) -> String {
        let options = [
            "scid=\(scid)", "log_level=warn", "audio=false", "video_codec=h264", "max_size=\(box)",
            "video_bit_rate=8000000", "max_fps=60", "tunnel_forward=true", "stay_awake=true", "show_touches=false",
            "power_off_on_close=false", "clipboard_autosync=false",
        ]
        return "CLASSPATH=\(onPhone) app_process / com.genymobile.scrcpy.Server \(RigSetup.scrcpy) \(options.joined(separator: " "))"
    }

    static func start(adb: String, serial: String, jar: URL) async throws -> ScrcpySession {
        let scid = String(format: "%08x", UInt32.random(in: 0..<0x7fff_ffff))
        guard try await Shell.run(adb, ["-s", serial, "push", jar.path, onPhone]).ok else {
            throw Failure("The screen helper could not be copied to the phone.")
        }
        let forward = try await Shell.run(adb, ["-s", serial, "forward", "tcp:0", "localabstract:scrcpy_\(scid)"])
        guard forward.ok, let port = UInt16(forward.out.trimmingCharacters(in: .whitespacesAndNewlines)) else {
            throw Failure("adb could not reach the phone.")
        }
        // Lives as long as the session: ending this adb ends the server on the phone.
        let server = Task.detached { _ = try? await Shell.run(adb, ["-s", serial, "shell", command(scid: scid)], keep: 0) }
        let unforward = PhoneCleanup.add {
            server.cancel()
            _ = try? await Shell.run(adb, ["-s", serial, "forward", "--remove", "tcp:\(port)"])
        }
        do {
            // The forward accepts at once, even before the phone listens: a socket that ends without
            // the first byte means not yet.
            for _ in 0..<40 {
                try Task.checkCancellation()
                let video = try await LocalSocket.open(port: port)
                if let first = await video.receive(), !first.isEmpty {
                    let control: LocalSocket
                    do { control = try await LocalSocket.open(port: port) } catch {
                        video.close()
                        throw error
                    }
                    // Nothing it says is used, but unread it would fill up.
                    Task.detached { while await control.receive() != nil {} }
                    return ScrcpySession(video: video, control: control, first: first.dropFirst()) {
                        video.close()
                        control.close()
                        await unforward()
                    }
                }
                video.close()
                try await Task.sleep(for: .milliseconds(250))
            }
            throw Failure("The screen helper did not start on the phone.")
        } catch {
            await unforward()
            throw error
        }
    }
}

/// One TCP connection to this Mac itself.
struct LocalSocket: Sendable {
    private let connection: NWConnection

    static func open(port: UInt16) async throws -> LocalSocket {
        let tcp = NWProtocolTCP.Options()
        tcp.noDelay = true // a touch must not wait for a second one
        let connection = NWConnection(
            host: "127.0.0.1", port: NWEndpoint.Port(rawValue: port)!, using: NWParameters(tls: nil, tcp: tcp))
        let isDone = Mutex(false)
        try await withCheckedThrowingContinuation { (opened: CheckedContinuation<Void, Error>) in
            connection.stateUpdateHandler = { state in
                let result: Result<Void, Error>
                switch state {
                case .ready: result = .success(())
                case .failed(let error), .waiting(let error): result = .failure(error)
                case .cancelled: result = .failure(CancellationError())
                default: return
                }
                let isFirst = isDone.withLock { done in
                    defer { done = true }
                    return !done
                }
                guard isFirst else { return }
                if case .failure = result { connection.cancel() }
                opened.resume(with: result)
            }
            connection.start(queue: .global(qos: .userInteractive))
        }
        return LocalSocket(connection: connection)
    }

    /// Nil once it has ended.
    func receive() async -> Data? {
        await withTaskCancellationHandler {
            await withCheckedContinuation { heard in
                connection.receive(minimumIncompleteLength: 1, maximumLength: 256 * 1024) { data, _, _, _ in
                    heard.resume(returning: data?.isEmpty == false ? data : nil)
                }
            }
        } onCancel: {
            connection.cancel()
        }
    }

    func send(_ data: Data) { connection.send(content: data, completion: .contentProcessed { _ in }) }

    func close() { connection.cancel() }
}
