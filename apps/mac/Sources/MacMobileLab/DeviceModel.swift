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
        for await snapshot in engine.snapshots { stream = snapshot }
        await streaming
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

    /// Set for a few seconds after a screenshot, to say where it went.
    private(set) var note: StreamSnapshot.Notice?

    /// The picture in the device's own pixels, saved where the browser viewer saves it.
    func takeScreenshot() async {
        guard let picture = await engine?.screenshot() else { return }
        let stamp = Date.now.formatted(.verbatim(
            "\(year: .defaultDigits)-\(month: .twoDigits)-\(day: .twoDigits) at \(hour: .twoDigits(clock: .twentyFourHour, hourCycle: .zeroBased)).\(minute: .twoDigits).\(second: .twoDigits)",
            timeZone: .current, calendar: .current))
        let file = URL.downloadsDirectory.appending(path: "\(name.replacing("/", with: "-")) \(stamp).png")
        let saved = await Self.write(picture, to: file)
        note = .init(
            id: (note?.id ?? 0) + 1, isError: !saved,
            text: saved ? "Screenshot saved to Downloads" : "The screenshot could not be saved to Downloads")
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
