import AVFoundation
import Foundation
import VideoToolbox

public enum StreamStatus: Sendable, Equatable {
    case connecting
    /// The rig answers, but there is no picture yet.
    case waiting
    case streaming
    /// The rig is not answering, and why when that is known.
    case lost(reason: String?)
}

/// Everything a window needs to know about the stream, as one value.
public struct StreamSnapshot: Sendable, Equatable {
    public struct Notice: Sendable, Equatable {
        public let id: Int
        public let isError: Bool
        public let text: String

        public init(id: Int, isError: Bool, text: String) {
            self.id = id
            self.isError = isError
            self.text = text
        }
    }

    public var status = StreamStatus.connecting
    /// Size of the picture on screen, in device-stream pixels.
    public var pictureSize = CGSize.zero
    /// The rig has the device open for this window. False while it is off or still starting.
    public var isOpen = false
    /// Reconnecting did not bring a picture, so the engine stopped trying.
    public var gaveUp = false
    /// False while another Mac drives this device and this one only watches.
    public var mayDrive = true
    public var fps = 0
    /// App to rig and back.
    public var roundTripMs: Double?
    /// Handing a frame to the decoder until its picture is on the layer.
    public var decodeMs: Double?
    public var notice: Notice?

    public init() {}
}

/// What a device's window streams from: the rig's devices, or a phone on this Mac's Wi-Fi.
public protocol DeviceStream: Actor {
    nonisolated var snapshots: AsyncStream<StreamSnapshot> { get }
    nonisolated var logs: AsyncStream<LogEvent> { get }
    /// Streams until the surrounding task is cancelled.
    func run() async
    nonisolated func send(_ message: ControlMessage)
    /// Whether anyone reads its log. Off at first: reading a log is work for the device and its Mac.
    nonisolated func want(logs: Bool)
    func screenshot() -> CGImage?
}

extension DeviceStream {
    /// For a device without a log of its own to ask for.
    public nonisolated func want(logs: Bool) {}
}

/// The stream path, off the main thread: socket, VideoToolbox, display layer. It starts at a key frame,
/// drops when behind, never queues, and reconnects when no picture comes.
public actor StreamEngine: DeviceStream {
    /// Frames inside the decoder past this mean we are behind: skip to the next key frame.
    private static let maxInFlight = 3
    /// After a short stall Wi-Fi hands over several pictures at once. The rig bounds how many, so all are shown.
    private static let maxBurst = 12
    /// On joining, the rig replays everything since its last key frame at once. That burst is
    /// not lag, and dropping it would leave a still screen black.
    private static let joinBurst = 120
    private static let joinWindow = Duration.milliseconds(500)

    private static let silence = Duration.seconds(5)
    private static let noPicture = Duration.seconds(4)
    private static let starved = Duration.milliseconds(1500)
    private static let resyncGap = Duration.seconds(6)
    private static let maxAutoResyncs = 3
    private static let noAnswer = Duration.seconds(15)

    // A serial queue of our own, so input sent from the main thread keeps its order and
    // nothing here waits behind other tasks.
    private nonisolated let queue = DispatchSerialQueue(label: "mobilerig.stream", qos: .userInteractive)
    public nonisolated var unownedExecutor: UnownedSerialExecutor { queue.asUnownedSerialExecutor() }

    /// Snapshots for the window: a slow reader only ever misses old ones.
    public nonisolated let snapshots: AsyncStream<StreamSnapshot>
    private let publishTo: AsyncStream<StreamSnapshot>.Continuation
    /// The device's log as it arrives. Lines are lost before memory is, if nobody reads them.
    public nonisolated let logs: AsyncStream<LogEvent>
    private let logsTo: AsyncStream<LogEvent>.Continuation

    private var link: RigLink
    /// The way to the rig now: the cable may have come or gone since the last connection.
    private let current: @Sendable () async -> RigLink?
    /// On Wi-Fi each picture is answered, and a word every 50 ms keeps both radios awake.
    private var isPaced = false
    private var wantsLogs = false
    /// This rig sends the log only when asked. An older one always sends it, and would refuse to be asked.
    private var canAskForLogs = false
    /// The one device this window shows.
    private let avd: String
    private let renderer: AVSampleBufferVideoRenderer
    private let clock = ContinuousClock()

    private var snapshot = StreamSnapshot() {
        didSet { if snapshot != oldValue { publishTo.yield(snapshot) } }
    }

    private var socket: URLSessionWebSocketTask?
    private var lastHeard = ContinuousClock.now
    private var pings: [Int: ContinuousClock.Instant] = [:]
    private var nextPing = 0

    private var decoder: VideoDecoder?
    /// Bumped with every new decoder, so a late picture from an old one is never shown.
    private var generation = 0
    private var inFlight = 0
    private var needKey = true
    private var askedKeyAt: ContinuousClock.Instant?
    private var joinedAt = ContinuousClock.now

    private var waitingSince: ContinuousClock.Instant?
    private var starvedSince: ContinuousClock.Instant?
    private var lastResync: ContinuousClock.Instant?
    private var autoResyncs = 0
    private var resyncing = false

    /// A `select` the rig has not answered yet. It answers every one, and opening can take seconds.
    private var selectingSince: ContinuousClock.Instant?
    /// The rig has said whether it can show our device on this connection.
    private var joined = false
    /// Pictures arriving now are our device's. A new connection starts on whatever the rig showed last.
    private var isOurs = false
    private var askingDevices = false
    private var lastAsked: ContinuousClock.Instant?

    /// What is on screen, for a screenshot.
    private var shown: CVPixelBuffer?

    private var drawn = 0
    private var decodeTotal = Duration.zero
    private var countedFrom = ContinuousClock.now

    public init(link: RigLink, avd: String, renderer: AVSampleBufferVideoRenderer, current: @escaping @Sendable () async -> RigLink?) {
        (self.link, self.current) = (link, current)
        self.avd = avd
        self.renderer = renderer
        (snapshots, publishTo) = AsyncStream.makeStream(bufferingPolicy: .bufferingNewest(1))
        (logs, logsTo) = AsyncStream.makeStream(bufferingPolicy: .bufferingNewest(300))
    }

    /// Streams until the surrounding task is cancelled.
    public func run() async {
        let ticker = Task {
            while !Task.isCancelled {
                tick()
                await followLink()
                try? await Task.sleep(for: .milliseconds(500))
            }
        }
        defer {
            ticker.cancel()
            publishTo.finish()
            logsTo.finish()
            // SwiftUI can keep a closed window's state; its decoder and last picture go now.
            dropDecoder()
            shown = nil
            renderer.flush(removingDisplayedImage: true) {}
        }
        while !Task.isCancelled {
            await connection()
            guard !resyncing else {
                resyncing = false
                continue
            }
            try? await Task.sleep(for: .seconds(1))
        }
    }

    /// Input, in the order it was sent. It is never held for later: a late tap is worse than a lost one.
    public nonisolated func send(_ message: ControlMessage) {
        queue.async { self.assumeIsolated { $0.write(message) } }
    }

    public nonisolated func want(logs: Bool) {
        queue.async { self.assumeIsolated { $0.wants(logs: logs) } }
    }

    private func wants(logs: Bool) {
        guard logs != wantsLogs else { return }
        wantsLogs = logs
        // Until the rig shows our device, it would read another's.
        guard canAskForLogs, isOurs || !logs else { return }
        // Its last lines come again.
        if logs { logsTo.yield(.restarted) }
        write(.logs(on: logs))
    }

    private func write(_ message: ControlMessage) {
        // Closing is reported by the receive loop, so a failed send needs nothing here.
        socket?.send(.string(message.json)) { _ in }
    }

    // MARK: Connection

    /// Moves to the other link as soon as there is one.
    private func followLink() async {
        guard let now = await current(), !now.isSame(as: link) else { return }
        link = now
        guard let socket, !resyncing else { return }
        resyncing = true
        socket.cancel(with: .normalClosure, reason: nil)
    }

    private func connection() async {
        let socket = link.streamSocket()
        self.socket = socket
        selectingSince = nil
        joined = false
        isOurs = false
        isPaced = false
        canAskForLogs = false
        askedKeyAt = nil
        dropDecoder()
        starvedSince = nil
        waitingSince = nil
        var heardFromRig = false
        lastHeard = clock.now
        joinedAt = clock.now
        pings = [:]
        socket.resume()
        ping()
        let pinger = Task {
            while !Task.isCancelled {
                try? await Task.sleep(for: isPaced ? .milliseconds(50) : .seconds(1))
                ping()
            }
        }
        defer {
            pinger.cancel()
            socket.cancel(with: .normalClosure, reason: nil)
            if self.socket === socket { self.socket = nil }
        }
        do {
            while !Task.isCancelled {
                heard(try await socket.receive())
                heardFromRig = true
            }
        } catch {
            guard !resyncing else { return }
            snapshot.status = .lost(reason: Self.words(for: error, closing: socket, heardFromRig: heardFromRig))
        }
    }

    /// Why the link closed, in words for the window. Never an address: error text can hold one.
    private static func words(
        for error: any Error, closing socket: URLSessionWebSocketTask, heardFromRig: Bool
    ) -> String? {
        if let said = socket.closeReason.flatMap({ String(data: $0, encoding: .utf8) }), !said.isEmpty {
            return said
        }
        return switch (error as? URLError)?.code {
        // PinnedTLS cancels a connection whose certificate is not the pinned one.
        case .cancelled: "Its certificate is not the one this Mac paired with."
        case .cannotConnectToHost: "mobilerigd is not running there."
        case .timedOut, .cannotFindHost: nil
        case .notConnectedToInternet: "Check that this app may use the local network, in System Settings, Privacy & Security."
        // On TLS 1.3 a refused certificate looks like a connection that closes before a word is said.
        default: heardFromRig ? nil : "It closed the connection. If this Mac was unpaired there, reset it here and pair again."
        }
    }

    private func ping() {
        guard !Task.isCancelled else { return }
        // A pulled cable closes nothing for minutes: silence is what says the rig is gone.
        if clock.now - lastHeard > Self.silence { snapshot.status = .lost(reason: nil) }
        if pings.count > 100 { pings = [:] }
        pings[nextPing] = clock.now
        write(.ping(id: nextPing))
        nextPing += 1
    }

    private func heard(_ message: URLSessionWebSocketTask.Message) {
        lastHeard = clock.now
        switch snapshot.status {
        case .connecting: snapshot.status = .waiting
        // Back after a silence on the same connection: a still device sends no new picture, and the
        // one on screen is still right.
        case .lost: snapshot.status = joined && snapshot.pictureSize != .zero ? .streaming : .waiting
        case .waiting, .streaming: break
        }
        // Every one, also those not shown: the rig counts them.
        if isPaced, case .data = message { write(.seen) }
        switch message {
        case .data(let data): if isOurs, let frame = VideoFrame(message: data) { show(frame) }
        case .string(let text) where text.hasPrefix(LogEvent.start): if isOurs { logsTo.yield(.batch(text)) }
        case .string(let text): if let message = RigMessage(json: text) { obey(message) }
        @unknown default: break
        }
    }

    private func obey(_ message: RigMessage) {
        switch message {
        case .pong(let id):
            // Twenty a second on Wi-Fi is more than a title needs.
            if let sent = pings.removeValue(forKey: id), !isPaced || id % 20 == 0 { snapshot.roundTripMs = (clock.now - sent).milliseconds }
        case .pace: isPaced = true
        case .logs: canAskForLogs = true
        case .drive(let allowed):
            snapshot.mayDrive = allowed
        case .notice(let isError, let text):
            snapshot.notice = .init(id: (snapshot.notice?.id ?? 0) + 1, isError: isError, text: text)
        case .device(let shown):
            let answered = selectingSince != nil
            selectingSince = nil
            if shown == avd {
                shows(true)
            } else if answered || (shown == nil && joined) {
                // It is off, or was stopped. The rig leaves us on what we had before: let go of that.
                if shown != nil { write(.select(avd: nil)) }
                shows(false)
            } else {
                isOurs = false
                select()
            }
        }
    }

    /// One at a time: mobilerigd opens the device on the first, and a repeat only gets in its way.
    private func select() {
        guard selectingSince == nil else { return }
        selectingSince = clock.now
        write(.select(avd: avd))
    }

    private func shows(_ ours: Bool) {
        guard !joined || ours != isOurs else { return }
        joined = true
        isOurs = ours
        // Pictures still in the decoder belong to the stream before this.
        dropDecoder()
        joinedAt = clock.now
        if ours {
            logsTo.yield(.restarted)
            if wantsLogs, canAskForLogs { write(.logs(on: true)) }
        }
        waitingSince = ours ? clock.now : nil
        var next = snapshot
        next.isOpen = ours
        next.mayDrive = true
        if !ours {
            autoResyncs = 0
            next.gaveUp = false
            renderer.flush(removingDisplayedImage: true, completionHandler: nil)
            next.pictureSize = .zero
            next.status = .waiting
        }
        snapshot = next
    }

    /// Opens the device once the rig has it running.
    private func openWhenRunning() async {
        guard !askingDevices, selectingSince == nil else { return }
        askingDevices = true
        lastAsked = clock.now
        defer { askingDevices = false }
        guard let devices = try? await link.devices().devices, !isOurs, socket != nil else { return }
        if devices.contains(where: { $0.avd == avd && $0.state == .running }) { select() }
    }

    // MARK: Pictures

    private func show(_ frame: VideoFrame) {
        let limit = clock.now - joinedAt < Self.joinWindow ? Self.joinBurst : isPaced ? Self.maxBurst : Self.maxInFlight
        if inFlight > limit { needKey = true }
        if needKey, !frame.isKey {
            if starvedSince == nil { starvedSince = clock.now }
            // Over Wi-Fi none comes by itself.
            if isPaced, askedKeyAt.map({ clock.now - $0 > .milliseconds(400) }) ?? true {
                askedKeyAt = clock.now
                write(.refresh)
            }
            return
        }
        let unit = AccessUnit(annexB: frame.annexB)
        do {
            if frame.isKey, let sps = unit.sps, let pps = unit.pps,
                let format = VideoDecoder.format(sps: sps, pps: pps), format != decoder?.format
            {
                dropDecoder()
                decoder = try VideoDecoder(format: format)
            }
            guard let decoder, !unit.lengthPrefixed.isEmpty else { return }
            let mine = generation
            let sent = clock.now
            try decoder.decode(unit) { [queue] picture in
                // Handed over once and not touched again by VideoToolbox.
                nonisolated(unsafe) let picture = picture
                queue.async { self.assumeIsolated { $0.decoded(picture, generation: mine, sent: sent) } }
            }
            needKey = false
            inFlight += 1
        } catch {
            // The next key frame starts over with a fresh decoder.
            dropDecoder()
        }
    }

    private func decoded(_ picture: CVPixelBuffer?, generation: Int, sent: ContinuousClock.Instant) {
        guard generation == self.generation else { return }
        inFlight -= 1
        guard let picture, let sample = Self.sample(showing: picture) else {
            needKey = true
            return
        }
        // Show the newest picture now, in place of any still waiting.
        if renderer.status == .failed || !renderer.isReadyForMoreMediaData { renderer.flush() }
        renderer.enqueue(sample)
        shown = picture

        drawn += 1
        decodeTotal += clock.now - sent
        waitingSince = nil
        starvedSince = nil
        autoResyncs = 0
        snapshot.gaveUp = false
        let size = CGSize(width: CVPixelBufferGetWidth(picture), height: CVPixelBufferGetHeight(picture))
        if snapshot.pictureSize != size { snapshot.pictureSize = size }
        if snapshot.status != .streaming { snapshot.status = .streaming }
    }

    /// The picture exactly as decoded, in the device's own pixels.
    public func screenshot() -> CGImage? {
        guard let shown else { return nil }
        var image: CGImage?
        VTCreateCGImageFromCVPixelBuffer(shown, options: nil, imageOut: &image)
        return image
    }

    package static func sample(showing picture: CVPixelBuffer) -> CMSampleBuffer? {
        guard let format = try? CMVideoFormatDescription(imageBuffer: picture),
            let sample = try? CMSampleBuffer(
                imageBuffer: picture, formatDescription: format,
                sampleTiming: CMSampleTimingInfo(
                    duration: .invalid, presentationTimeStamp: .zero, decodeTimeStamp: .invalid)
            )
        else { return nil }
        sample.sampleAttachments[0][.displayImmediately] = true
        return sample
    }

    private func dropDecoder() {
        decoder = nil
        generation += 1
        inFlight = 0
        needKey = true
    }

    // MARK: Upkeep

    private func tick() {
        watchdog()
        // Listing devices is real work for the rig, so not on every tick.
        if joined, !isOurs, lastAsked.map({ clock.now - $0 >= .seconds(2) }) ?? true {
            Task { await openWhenRunning() }
        }
        let elapsed = (clock.now - countedFrom).milliseconds
        guard elapsed >= 900 else { return }
        var next = snapshot
        next.fps = Int((Double(drawn) * 1000 / elapsed).rounded())
        next.decodeMs = drawn > 0 ? decodeTotal.milliseconds / Double(drawn) : nil
        snapshot = next
        drawn = 0
        decodeTotal = .zero
        countedFrom = clock.now
    }

    /// A still screen sends nothing new, so a lost key frame would leave it black for good.
    /// Reconnecting makes the rig replay its latest one.
    private func watchdog() {
        let now = clock.now
        if case .lost = snapshot.status { return }
        guard !resyncing, let socket else { return }
        if let lastResync, now - lastResync < Self.resyncGap { return }
        let noPicture = waitingSince.map { now - $0 > Self.noPicture } ?? false
        let starved = starvedSince.map { now - $0 > Self.starved } ?? false
        let unanswered = selectingSince.map { now - $0 > Self.noAnswer } ?? false
        guard noPicture || starved || unanswered else { return }
        guard autoResyncs < Self.maxAutoResyncs else {
            snapshot.gaveUp = true
            return
        }
        autoResyncs += 1
        lastResync = now
        resyncing = true
        dropDecoder()
        socket.cancel(with: .normalClosure, reason: nil)
    }
}

extension Duration {
    fileprivate var milliseconds: Double { self / .milliseconds(1) }
}
