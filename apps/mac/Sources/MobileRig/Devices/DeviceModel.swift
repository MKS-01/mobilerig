import AVFoundation
import MobileRigPhone
import MobileRigStream
import MobileRigTools
import Observation
import UniformTypeIdentifiers

/// One device's window: its stream, and what it can be told to do.
@Observable
final class DeviceModel {
    let avd: String
    let rig: RigModel
    /// Without its figures, which change every second: whatever reads this would be drawn again each time.
    private(set) var stream = StreamSnapshot()
    /// For the title alone.
    private(set) var figures: (fps: Int, roundTripMs: Double?) = (0, nil)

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
    /// An app in droidsim: no Home or Recents, and only its own log.
    var isApp: Bool { avd.hasPrefix(QuickRunModel.mark) }
    /// Changes when the app starts again under the same window.
    var run: Int { app.flatMap { rig.droidsim?.runs[$0.id]?.number } ?? 0 }
    var app: QuickRunModel.App? { isApp ? rig.droidsim?.app(shownAs: avd) : nil }

    /// Which log window is its.
    var logs: (id: String, value: String) { app.map { ("quick-logs", $0.id) } ?? ("logs", rig.windowID(avd)) }

    /// Which Mac runs it; nil for a phone or an iPhone of this Mac's, and an app.
    var placeName: String? { isOnThisMac || isApp ? nil : rig.placeName }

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
        } else if isApp {
            guard let app, let screen = rig.droidsim?.runs[app.id]?.screen else { return }
            engine = DroidEngine(screen, app: app.file, renderer: renderer)
        } else if isOnThisMac {
            guard let adb = Adb.find() else { return }
            engine = PhoneEngine(id: avd, adb: adb, renderer: renderer)
        } else {
            // The rig model says why when this Mac isn't paired.
            guard let link = try? await rig.paired() else { return }
            engine = StreamEngine(link: link, avd: avd, renderer: renderer) { [weak rig] in await rig?.linkNow }
        }
        self.engine = engine
        rig.screens[avd] = self
        askForLogs()
        defer {
            self.engine = nil
            if rig.screens[avd] === self { rig.screens[avd] = nil }
        }
        async let streaming: Void = engine.run()
        async let logging: Void = isApp ? () : follow(engine.logs)
        for await snapshot in engine.snapshots { take(snapshot) }
        _ = await (streaming, logging)
    }

    /// The log is read only for a log window or an agent.
    func askForLogs() { engine?.want(logs: rig.wantsLog(of: avd)) }

    private func take(_ snapshot: StreamSnapshot) {
        if figures != (snapshot.fps, snapshot.roundTripMs) { figures = (snapshot.fps, snapshot.roundTripMs) }
        var rest = snapshot
        (rest.fps, rest.roundTripMs, rest.decodeMs) = (0, nil, nil)
        if rest != stream { stream = rest }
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

    /// The window it is shown in, for the Size menu.
    @ObservationIgnored weak var chrome: ChromeView?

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

    /// Shown over the screen for as long as it is true.
    private(set) var isRecording = false

    /// A clip of the screen, in Downloads. It ends when this window's stream does. Nil without one.
    func record(seconds: Int) -> ClipRecorder? {
        guard let engine, !isRecording else { return nil }
        let recorder = ClipRecorder(to: downloadsFile("mp4"), seconds: seconds) { await engine.still() }
        isRecording = true
        Task {
            let clip = await recorder.ended()
            isRecording = false
            say(clip == nil ? "The clip could not be saved to Downloads" : "Clip saved to Downloads", isError: clip == nil)
        }
        return recorder
    }

    /// Said over the screen, so the person sees who pressed.
    func agentDid(_ words: String) { say(words) }

    /// An app on its way to the device, from here or from the list.
    var install: RigModel.Install? { rig.installs[avd] }

    func install(_ files: [URL]) async {
        // An app has nowhere to install another: that one gets a window of its own.
        if isApp { return say("Choose it in the panel, next to droidsim") }
        let outcome = await rig.install(files, on: avd)
        say(outcome.text, isError: !outcome.ok)
    }

    /// Names given out since the app started: a clip's file is there only a moment after its name is.
    private static var given: Set<String> = []

    /// Named for the device and the time, and by nobody else. Two devices can share a name, and a second.
    private func downloadsFile(_ type: String) -> URL {
        let stamp = Date.now.formatted(.verbatim(
            "\(year: .defaultDigits)-\(month: .twoDigits)-\(day: .twoDigits) at \(hour: .twoDigits(clock: .twentyFourHour, hourCycle: .zeroBased)).\(minute: .twoDigits).\(second: .twoDigits)",
            timeZone: .current, calendar: .current))
        let base = "\(name.replacing("/", with: "-")) \(stamp)"
        var (file, copy) = (URL.downloadsDirectory.appending(path: "\(base).\(type)"), 1)
        while Self.given.contains(file.path) || FileManager.default.fileExists(atPath: file.path) {
            copy += 1
            file = URL.downloadsDirectory.appending(path: "\(base) \(copy).\(type)")
        }
        Self.given.insert(file.path)
        return file
    }

    func takeScreenshot() async {
        if let picture = await picture() { await save(picture) }
    }

    /// The picture in the device's own pixels. Where it was saved, or nil.
    @discardableResult func save(_ picture: CGImage) async -> URL? {
        let file = downloadsFile("png")
        let saved = await Self.write(picture, to: file)
        say(saved ? "Screenshot saved to Downloads" : "The screenshot could not be saved to Downloads", isError: !saved)
        return saved ? file : nil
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
