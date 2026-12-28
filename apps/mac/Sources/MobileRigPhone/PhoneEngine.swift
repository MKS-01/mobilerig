import AVFoundation
import Foundation
import MobileRigSetup
import MobileRigShared
import MobileRigStream

/// A phone's screen and input over Wi-Fi, with the same face as the rig's stream. Every picture is
/// decoded and the newest is shown.
public actor PhoneEngine: DeviceStream {
    private nonisolated let queue = DispatchSerialQueue(label: "mobilerig.phone", qos: .userInteractive)
    public nonisolated var unownedExecutor: UnownedSerialExecutor { queue.asUnownedSerialExecutor() }

    public nonisolated let snapshots: AsyncStream<StreamSnapshot>
    private let publishTo: AsyncStream<StreamSnapshot>.Continuation
    public nonisolated let logs: AsyncStream<LogEvent>
    private let logsTo: AsyncStream<LogEvent>.Continuation

    private let id: String
    private let adb: String
    private let renderer: AVSampleBufferVideoRenderer
    private let jar: @Sendable () async throws -> URL

    private var snapshot = StreamSnapshot() {
        didSet { if snapshot != oldValue { publishTo.yield(snapshot) } }
    }

    private var link: LocalSocket?
    private var serial: String?
    private var isDown = false
    private var decoder = PhoneDecoder()
    private var shown: CVPixelBuffer?
    private var drawn = 0
    private var wantsLogs = false
    private var hasLogged = false
    /// Ends the log's reader that runs.
    private var endLog: (@Sendable () async -> Void)?

    public init(id: String, adb: String, renderer: AVSampleBufferVideoRenderer) {
        self.init(id: id, adb: adb, renderer: renderer) { try PhoneSession.program() }
    }

    init(id: String, adb: String, renderer: AVSampleBufferVideoRenderer, jar: @escaping @Sendable () async throws -> URL) {
        (self.id, self.adb, self.renderer, self.jar) = (id, adb, renderer, jar)
        (snapshots, publishTo) = AsyncStream.makeStream(bufferingPolicy: .bufferingNewest(1))
        (logs, logsTo) = AsyncStream.makeStream(bufferingPolicy: .bufferingNewest(300))
    }

    public func run() async {
        let ticker = Task {
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(1))
                (snapshot.fps, drawn) = (drawn, 0)
            }
        }
        defer {
            ticker.cancel()
            publishTo.finish()
            logsTo.finish()
            decoder.stop()
            shown = nil
            renderer.flush(removingDisplayedImage: true) {}
        }
        while !Task.isCancelled {
            var reason: String?
            do { try await session() } catch let failure as PhoneSession.Failure {
                reason = failure.what
            } catch {
                // Never adb's or the socket's own words: they can name the phone.
            }
            guard !Task.isCancelled else { return }
            snapshot.status = .lost(reason: reason)
            snapshot.isOpen = false
            try? await Task.sleep(for: .seconds(2))
        }
    }

    private func session() async throws {
        if case .lost = snapshot.status {} else { snapshot.status = .connecting }
        guard let phone = try await Adb.phones(adb).first(where: { $0.id == id }) else { return snapshot.status = .lost(reason: nil) }
        let session = try await PhoneSession.start(adb: adb, serial: phone.serial, jar: try await jar())
        defer {
            let endLog = endLog
            Task.detached {
                await endLog?()
                await session.stop()
            }
            (link, serial, isDown, self.endLog) = (nil, nil, false, nil)
            decoder.stop()
        }
        (link, serial) = (session.link, phone.serial)
        startLog()
        snapshot.status = .waiting
        snapshot.isOpen = true
        var video = PhoneVideo()
        var bytes: Data? = session.first
        while let piece = bytes, !Task.isCancelled {
            for item in try video.push(piece) { try take(item) }
            bytes = await session.link.receive()
        }
    }

    public nonisolated func want(logs: Bool) {
        queue.async { self.assumeIsolated { $0.wants(logs: logs) } }
    }

    private func wants(logs: Bool) {
        guard logs != wantsLogs else { return }
        (wantsLogs, hasLogged) = (logs, false)
        if logs { return startLog() }
        let endLog = endLog
        self.endLog = nil
        Task.detached { await endLog?() }
    }

    private func startLog() {
        guard wantsLogs, endLog == nil, let serial else { return }
        // Its last lines once. After a reconnect only new ones, since those shown are still right.
        let last = hasLogged ? 1 : Logcat.history
        if !hasLogged { logsTo.yield(.restarted) }
        hasLogged = true
        let log = Task.detached { [adb, logsTo] in await Logcat.follow(adb: adb, serial: serial, last: last, into: logsTo) }
        endLog = PhoneCleanup.add { log.cancel() }
    }

    private func take(_ item: PhoneVideo.Item) throws {
        switch item {
        case .size:
            break // the pictures say it too
        case .config(let bytes):
            try decoder.configure(bytes)
        case .frame(let bytes):
            link?.send(PhoneMessage.gotPicture)
            try decoder.decode(bytes) { [queue] picture, generation in
                // Handed over once and not touched again by VideoToolbox.
                nonisolated(unsafe) let picture = picture
                queue.async { self.assumeIsolated { $0.decoded(picture, generation) } }
            }
        }
    }

    private func decoded(_ picture: CVPixelBuffer, _ generation: Int) {
        guard decoder.isCurrent(generation), renderer.show(picture) else { return }
        shown = picture
        drawn += 1
        snapshot.pictureSize = picture.pixelSize
        snapshot.status = .streaming
    }

    // MARK: Input

    public nonisolated func send(_ message: ControlMessage) {
        queue.async { self.assumeIsolated { $0.write(message) } }
    }

    private func write(_ message: ControlMessage) {
        guard let link else { return }
        switch message {
        case .touch(let x, let y, let down):
            guard down || isDown else { return }
            let phase: PhoneMessage.Phase = !down ? .up : isDown ? .move : .down
            isDown = down
            link.send(PhoneMessage.touch(phase, x: x, y: y))
        case .key(let key):
            if let code = PhoneMessage.keycodes[key] {
                link.send(PhoneMessage.key(down: true, code))
                // Samsung's navigation can drop a down and up with one time between them.
                Task {
                    try? await Task.sleep(for: .milliseconds(50))
                    link.send(PhoneMessage.key(down: false, code))
                }
            } else if key.count == 1 {
                link.send(PhoneMessage.text(key))
            }
        case .rotate(let to):
            Task { await rotate(to) }
        case .ping, .posture, .select, .seen, .refresh, .logs:
            break
        }
    }

    private func rotate(_ to: ControlMessage.Orientation) async {
        guard let serial else { return }
        // Auto-rotate off first, or the phone turns straight back.
        let line = "settings put system accelerometer_rotation 0; settings put system user_rotation \(to == .landscape ? 1 : 0)"
        let ok = (try? await Shell.run(adb, ["-s", serial, "shell", line]).ok) == true
        snapshot.say(ok ? "Auto-rotate is now off on the phone" : "The phone did not turn", isError: !ok)
    }

    public func screenshot() -> CGImage? { shown?.image }
}
