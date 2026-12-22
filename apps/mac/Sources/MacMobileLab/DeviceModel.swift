import AVFoundation
import LabStream
import Observation
import UniformTypeIdentifiers

/// One device's window: its stream, and what it can be told to do.
@Observable
final class DeviceModel {
    let avd: String
    let rig: RigModel
    private(set) var stream = StreamSnapshot()

    @ObservationIgnored private var engine: StreamEngine?

    init(avd: String, rig: RigModel) {
        self.avd = avd
        self.rig = rig
    }

    var device: RigDevice? { rig.device(avd) }
    var name: String { device?.name ?? "Device" }
    var isIOS: Bool { device?.platform == .ios }

    var isLive: Bool { stream.status == .streaming }
    var canDrive: Bool { isLive && stream.mayDrive }

    /// Streams into the renderer until the task is cancelled.
    func run(on renderer: AVSampleBufferVideoRenderer) async {
        // The rig model says why when this Mac isn't paired.
        guard let link = try? await rig.paired() else { return }
        // Handed over: from here only the engine's queue touches it, which AVFoundation allows.
        nonisolated(unsafe) let renderer = renderer
        let engine = StreamEngine(link: link, avd: avd, renderer: renderer)
        self.engine = engine
        defer { self.engine = nil }
        async let streaming: Void = engine.run()
        async let logging: Void = follow(engine.logs)
        for await snapshot in engine.snapshots { stream = snapshot }
        _ = await (streaming, logging)
    }

    private func follow(_ logs: AsyncStream<LogEvent>) async {
        let log = rig.log(of: avd)
        log.isFollowing = true
        defer { log.isFollowing = false }
        for await event in logs {
            switch event {
            case .restarted: log.clear()
            case .batch(let text): log.add(await LogEvent.lines(in: text))
            }
        }
    }

    var isLandscape: Bool { stream.pictureSize.width > stream.pictureSize.height }

    func rotate() { send(.rotate(isLandscape ? .portrait : .landscape)) }

    /// The way the body turns next: its top goes to the left, then back up.
    var rotateSymbol: String { isLandscape ? "rotate.right" : "rotate.left" }

    /// The ways it folds, or none.
    var postures: [Posture] { device?.postures ?? [] }

    /// The picture tells closed from open, whoever folded it. Half open looks like open to the rig.
    var posture: Posture {
        let picture = stream.pictureSize
        guard picture != .zero else { return .open }
        if min(picture.width, picture.height) / max(picture.width, picture.height) < 0.6 { return .closed }
        return rig.postures[avd] == .half ? .half : .open
    }

    func fold(to posture: Posture) {
        guard canDrive, posture != self.posture else { return }
        rig.postures[avd] = posture
        send(.posture(posture))
    }

    /// What the last screenshot or install came to, said for a few seconds.
    private(set) var note: StreamSnapshot.Notice?

    private func say(_ text: String, isError: Bool = false) {
        note = .init(id: (note?.id ?? 0) + 1, isError: isError, text: text)
    }

    /// An app on its way to the device.
    struct Install: Equatable {
        let app: String
        /// How much has left this Mac, 0 to 1; nil while it is packed here or installed there.
        var sent: Double?
        var words = "Preparing"
    }

    private(set) var install: Install?

    /// Any paired Mac may install, also one that is only watching: that is the rig's rule.
    func install(_ files: [URL]) async {
        guard install == nil else { return say("One app at a time", isError: true) }
        guard files.count == 1, let file = files.first else { return say("Drop one app at a time", isError: true) }
        guard let device, device.state == .running else { return say("\(name) is not running", isError: true) }
        let app = file.deletingPathExtension().lastPathComponent
        install = Install(app: app)
        let folder = URL.temporaryDirectory.appending(path: "mml-install-\(UUID().uuidString)")
        defer {
            install = nil
            try? FileManager.default.removeItem(at: folder)
        }
        do {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            let upload = try await AppFile.ready(file, for: device.platform, in: folder)
            let reply = try await rig.paired().install(upload, on: avd) { [weak self] sent in
                Task { @MainActor in self?.progressed(to: sent) }
            }
            say(reply.ok ? "Installed \(app)" : reply.text, isError: !reply.ok)
        } catch let problem as AppFile.Problem {
            say(problem.localizedDescription, isError: true)
        } catch let problem as RigLink.Problem {
            say(problem.localizedDescription, isError: true)
        } catch {
            say("\(app) did not get to \(rig.name)", isError: true)
        }
    }

    private func progressed(to sent: Double) {
        // Each report hops here on its own, so a late one must not move the bar back.
        guard let now = install, now.words != "Installing", sent > now.sent ?? 0 else { return }
        install?.sent = sent < 1 ? sent : nil
        install?.words = sent < 1 ? "Sending" : "Installing"
    }

    /// The picture in the device's own pixels, saved where the browser viewer saves it.
    func takeScreenshot() async {
        guard let picture = await engine?.screenshot() else { return }
        let stamp = Date.now.formatted(.verbatim(
            "\(year: .defaultDigits)-\(month: .twoDigits)-\(day: .twoDigits) at \(hour: .twoDigits(clock: .twentyFourHour, hourCycle: .zeroBased)).\(minute: .twoDigits).\(second: .twoDigits)",
            timeZone: .current, calendar: .current))
        let file = URL.downloadsDirectory.appending(path: "\(name.replacing("/", with: "-")) \(stamp).png")
        let saved = await Self.write(picture, to: file)
        say(saved ? "Screenshot saved to Downloads" : "The screenshot could not be saved to Downloads", isError: !saved)
    }

    @concurrent private static func write(_ picture: CGImage, to file: URL) async -> Bool {
        guard let png = CGImageDestinationCreateWithURL(file as CFURL, UTType.png.identifier as CFString, 1, nil) else { return false }
        CGImageDestinationAddImage(png, picture, nil)
        return CGImageDestinationFinalize(png)
    }

    func send(_ message: ControlMessage) {
        // The rig refuses input from a Mac that is only watching; not sending it is quieter.
        guard canDrive else { return }
        engine?.send(message)
    }
}
