import AVFoundation
import MobileRigPhone
import MobileRigStream
import Observation
import UniformTypeIdentifiers

/// One device's window: its stream, and what it can be told to do.
@Observable
final class DeviceModel {
    let avd: String
    let rig: RigModel
    private(set) var stream = StreamSnapshot()

    @ObservationIgnored private var engine: (any DeviceStream)?

    init(avd: String, rig: RigModel) {
        self.avd = avd
        self.rig = rig
    }

    var device: RigDevice? { rig.device(avd) }
    var name: String { device?.name ?? (isIPhone ? "iPhone" : isOnThisMac ? "Phone" : "Device") }
    var isIOS: Bool { device?.platform == .ios || isIPhone }
    /// A real iPhone. Turning it, and reading its logs, are not built.
    var isIPhone: Bool { avd.hasPrefix("iphone-") }
    var handset: String { name.hasPrefix("iPad") ? "iPad" : "iPhone" }
    /// A phone this Mac streams from itself. Known by its id, so it holds also while the phone is away.
    var isOnThisMac: Bool { isIPhone || avd.hasPrefix("wifi-") }

    var isLive: Bool { stream.status == .streaming }
    var canDrive: Bool { isLive && stream.mayDrive }

    /// Streams into the renderer until the task is cancelled.
    func run(on renderer: AVSampleBufferVideoRenderer) async {
        // Handed over: from here only the engine's queue touches it, which AVFoundation allows.
        nonisolated(unsafe) let renderer = renderer
        let engine: any DeviceStream
        if isIPhone {
            guard let tool = Devicectl.find(), let helper = IPhoneEngine.bundled else { return }
            engine = IPhoneEngine(id: avd, devicectl: tool, helper: helper, renderer: renderer)
        } else if isOnThisMac {
            guard let adb = Adb.find() else { return }
            engine = PhoneEngine(id: avd, adb: adb, renderer: renderer)
        } else {
            // The rig model says why when this Mac isn't paired.
            guard let link = try? await rig.paired() else { return }
            engine = StreamEngine(link: link, avd: avd, renderer: renderer)
        }
        self.engine = engine
        rig.screens[avd] = self
        defer {
            self.engine = nil
            if rig.screens[avd] === self { rig.screens[avd] = nil }
        }
        async let streaming: Void = engine.run()
        async let logging: Void = follow(engine.logs)
        async let picturing: Void = sharePictures(of: engine)
        for await snapshot in engine.snapshots { stream = snapshot }
        _ = await (streaming, logging, picturing)
    }

    /// A small one every few seconds, only while a list that shows them is open.
    private func sharePictures(of engine: any DeviceStream) async {
        while !Task.isCancelled {
            if rig.showsPictures {
                let picture = await engine.thumbnail(height: 208)
                // The window can close while it is made.
                guard !Task.isCancelled else { return }
                rig.pictures[avd] = picture
            }
            try? await Task.sleep(for: .seconds(rig.pictures[avd] == nil ? 1 : 3))
        }
    }

    private func follow(_ logs: AsyncStream<LogEvent>) async {
        let log = rig.log(of: avd)
        log.isFollowing = true
        defer { log.isFollowing = false }
        for await event in logs {
            switch event {
            case .restarted: log.clear()
            case .batch(let text): log.add(await LogEvent.lines(in: text))
            case .lines(let lines): log.add(lines)
            }
        }
    }

    var isLandscape: Bool { stream.pictureSize.width > stream.pictureSize.height }

    /// Not the same as a wide picture: the open iPhone Duo is wide while upright.
    var isOnItsSide: Bool { isLandscape != (isIOS && !postures.isEmpty && posture != .closed) }

    func rotate() { if !isIPhone { send(.rotate(isOnItsSide ? .portrait : .landscape)) } }

    /// The way the body turns next: its top goes to the left, then back up.
    var rotateSymbol: String { isOnItsSide ? "rotate.right" : "rotate.left" }

    /// The ways it folds, or none.
    var postures: [Posture] { device?.postures ?? [] }

    /// The picture tells closed from open, whoever folded it. Half open looks like open to the rig.
    var posture: Posture {
        let picture = stream.pictureSize
        guard picture != .zero else { return .open }
        // The iPhone Duo's two screens are nearly one shape: 0.687 closed, 0.703 open.
        if min(picture.width, picture.height) / max(picture.width, picture.height) < (isIOS ? 0.695 : 0.6) { return .closed }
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

    /// The picture on screen now, at its own size.
    func picture() async -> CGImage? { await engine?.screenshot() }

    /// Said over the screen, so the person sees who pressed.
    func agentDid(_ words: String) { say(words) }

    /// An app on its way to the device, from here or from the list.
    var install: RigModel.Install? { rig.installs[avd] }

    func install(_ files: [URL]) async {
        let outcome = await rig.install(files, on: avd)
        say(outcome.text, isError: !outcome.ok)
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
