import AVFoundation
import Foundation
import MobileRigSetup
import MobileRigStream
import VideoToolbox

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

    private var control: LocalSocket?
    private var serial: String?
    private var screen = (width: 1, height: 1)
    private var isDown = false
    private var decoder: VideoDecoder?
    private var generation = 0
    private var shown: CVPixelBuffer?
    private var drawn = 0
    private var hasLogged = false

    public init(id: String, adb: String, renderer: AVSampleBufferVideoRenderer) {
        self.init(id: id, adb: adb, renderer: renderer) { try await ScrcpySession.jar() }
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
            (decoder, shown) = (nil, nil)
            renderer.flush(removingDisplayedImage: true) {}
        }
        while !Task.isCancelled {
            var reason: String?
            do { try await session() } catch let failure as ScrcpySession.Failure {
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
        let session = try await ScrcpySession.start(adb: adb, serial: phone.serial, jar: try await jar())
        // Cleared once, not on every reconnect: the phone sends only new lines, so the old ones are gone for good.
        if !hasLogged { logsTo.yield(.restarted) }
        hasLogged = true
        let log = Task.detached { [adb, logsTo] in await Logcat.follow(adb: adb, serial: phone.serial, into: logsTo) }
        let endLog = PhoneCleanup.add { log.cancel() }
        defer {
            Task.detached {
                await endLog()
                await session.stop()
            }
            (control, serial, decoder, isDown) = (nil, nil, nil, false)
            generation += 1
        }
        (control, serial) = (session.control, phone.serial)
        snapshot.status = .waiting
        snapshot.isOpen = true
        var video = ScrcpyVideo()
        var bytes: Data? = session.first
        while let piece = bytes, !Task.isCancelled {
            for item in try video.push(piece) { try take(item) }
            bytes = await session.video.receive()
        }
    }

    private func take(_ item: ScrcpyVideo.Item) throws {
        switch item {
        case .size(let width, let height):
            screen = (width, height)
        case .config(let bytes):
            let sets = AccessUnit(annexB: bytes)
            guard let sps = sets.sps, let pps = sets.pps, let format = VideoDecoder.format(sps: sps, pps: pps), format != decoder?.format
            else { return }
            generation += 1
            decoder = try VideoDecoder(format: format)
        case .frame(let bytes):
            let unit = AccessUnit(annexB: bytes)
            guard let decoder, !unit.lengthPrefixed.isEmpty else { return }
            let mine = generation
            try decoder.decode(unit) { [queue] picture in
                // Handed over once and not touched again by VideoToolbox.
                nonisolated(unsafe) let picture = picture
                queue.async { self.assumeIsolated { $0.decoded(picture, generation: mine) } }
            }
        }
    }

    private func decoded(_ picture: CVPixelBuffer?, generation: Int) {
        guard generation == self.generation, let picture, let sample = StreamEngine.sample(showing: picture) else { return }
        if renderer.status == .failed || !renderer.isReadyForMoreMediaData { renderer.flush() }
        renderer.enqueue(sample)
        shown = picture
        drawn += 1
        snapshot.pictureSize = CGSize(width: CVPixelBufferGetWidth(picture), height: CVPixelBufferGetHeight(picture))
        snapshot.status = .streaming
    }

    // MARK: Input

    public nonisolated func send(_ message: ControlMessage) {
        queue.async { self.assumeIsolated { $0.write(message) } }
    }

    private func write(_ message: ControlMessage) {
        guard let control else { return }
        switch message {
        case .touch(let x, let y, let down):
            guard down || isDown else { return }
            let action: ScrcpyControl.Action = !down ? .up : isDown ? .move : .down
            isDown = down
            control.send(ScrcpyControl.touch(action, x: x, y: y, width: screen.width, height: screen.height))
        case .key(let key):
            if let code = ScrcpyControl.keycodes[key] {
                control.send(ScrcpyControl.key(.down, code: code))
                // Samsung's navigation can drop a down and up with one time between them.
                Task {
                    try? await Task.sleep(for: .milliseconds(50))
                    control.send(ScrcpyControl.key(.up, code: code))
                }
            } else if key.count == 1 {
                control.send(ScrcpyControl.text(key))
            }
        case .rotate(let to):
            Task { await rotate(to) }
        case .ping, .posture, .select:
            break
        }
    }

    private func rotate(_ to: ControlMessage.Orientation) async {
        guard let serial else { return }
        // Auto-rotate off first, or the phone turns straight back.
        let line = "settings put system accelerometer_rotation 0; settings put system user_rotation \(to == .landscape ? 1 : 0)"
        let ok = (try? await Shell.run(adb, ["-s", serial, "shell", line]).ok) == true
        snapshot.notice = .init(
            id: (snapshot.notice?.id ?? 0) + 1, isError: !ok,
            text: ok ? "Auto-rotate is now off on the phone" : "The phone did not turn")
    }

    public func screenshot() -> CGImage? {
        guard let shown else { return nil }
        var image: CGImage?
        VTCreateCGImageFromCVPixelBuffer(shown, options: nil, imageOut: &image)
        return image
    }

    public func thumbnail(height: Int) async -> CGImage? {
        guard let shown else { return nil }
        nonisolated(unsafe) let picture = shown
        return await StreamEngine.shrink(picture, to: height)
    }
}
