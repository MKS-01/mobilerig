import Foundation
import MobileRigSetup
import Network
import Synchronization

/// Our program running on an Android phone (native/mobilerig-android), reached through an `adb forward` on this
/// Mac's loopback: its video in, input out, over one connection.
struct PhoneSession: Sendable {
    struct Failure: LocalizedError {
        let what: String
        var errorDescription: String? { what }
        init(_ what: String) { self.what = what }
    }

    let link: LocalSocket
    let first: Data
    private let close: @Sendable () async -> Void

    func stop() async { await close() }

    private static let onPhone = "/data/local/tmp/mobilerig-android.jar"

    /// The program as the app carries it.
    static func program() throws -> URL {
        guard let file = Bundle.main.url(forResource: "mobilerig-android", withExtension: "jar", subdirectory: "Rig") else {
            throw Failure("This copy of the app was built without the Android SDK, so it can't show this phone's screen.")
        }
        return file
    }

    /// Every value on this line is ours.
    static func command(_ name: String) -> String { "CLASSPATH=\(onPhone) app_process / io.github.mks01.mobilerig.Main \(name)" }

    static func start(adb: String, serial: String, jar: URL) async throws -> PhoneSession {
        // A new one each time: a program from before may still be ending.
        let name = "mobilerig_" + String(format: "%016llx", UInt64.random(in: .min ... .max))
        guard try await Shell.run(adb, ["-s", serial, "push", jar.path, onPhone]).ok else {
            throw Failure("The screen helper could not be copied to the phone.")
        }
        let forward = try await Shell.run(adb, ["-s", serial, "forward", "tcp:0", "localabstract:\(name)"])
        guard forward.ok, let port = UInt16(forward.out.trimmingCharacters(in: .whitespacesAndNewlines)) else {
            throw Failure("adb could not reach the phone.")
        }
        let running = Task.detached { _ = try? await Shell.run(adb, ["-s", serial, "shell", command(name)], keep: 0) }
        let open = Held()
        let end = PhoneCleanup.add {
            // The program sees the connection end, puts the phone's own setting back and stops; adb goes after it.
            open.close()
            let limit = Task {
                try await Task.sleep(for: .seconds(1)) // quitting waits 2 in all
                running.cancel()
            }
            await running.value
            limit.cancel()
            _ = try? await Shell.run(adb, ["-s", serial, "forward", "--remove", "tcp:\(port)"])
        }
        do {
            // The forward accepts at once, even before the phone listens: a socket that ends without
            // a byte means not yet.
            for _ in 0..<100 {
                try Task.checkCancellation()
                let link = try await LocalSocket.open(port: port)
                if let first = await link.receive() {
                    open.link.withLock { $0 = link }
                    return PhoneSession(link: link, first: first, close: end)
                }
                link.close()
                try await Task.sleep(for: .milliseconds(100))
            }
            throw Failure("The screen helper did not start on the phone.")
        } catch {
            running.cancel()
            await end()
            throw error
        }
    }
}

/// The connection, once there is one, for whatever ends it.
private final class Held: Sendable {
    let link = Mutex<LocalSocket?>(nil)
    func close() { link.withLock { $0 }?.close() }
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
