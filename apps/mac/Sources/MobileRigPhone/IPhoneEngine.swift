import AVFoundation
import Foundation
import MobileRigStream
import Synchronization
import VideoToolbox

/// A real iPhone's screen and input, with the same face as the rig's stream. The `mobilerig-iphone` program
/// beside the app talks to the phone; this decodes what it prints and tells it what was pressed.
public actor IPhoneEngine: DeviceStream {
    private nonisolated let queue = DispatchSerialQueue(label: "mobilerig.iphone", qos: .userInteractive)
    public nonisolated var unownedExecutor: UnownedSerialExecutor { queue.asUnownedSerialExecutor() }

    public nonisolated let snapshots: AsyncStream<StreamSnapshot>
    private let publishTo: AsyncStream<StreamSnapshot>.Continuation
    public nonisolated let logs: AsyncStream<LogEvent>

    private let id: String
    private let devicectl: String
    private let helper: String
    private let renderer: AVSampleBufferVideoRenderer

    private var snapshot = StreamSnapshot() {
        didSet { if snapshot != oldValue { publishTo.yield(snapshot) } }
    }

    private var commands: FileHandle?
    private var screen = CGSize.zero
    private var isDown = false
    private var decoder: VideoDecoder?
    private var generation = 0
    private var shown: CVPixelBuffer?
    private var drawn = 0

    /// The program as the app carries it.
    public static var bundled: String? { Bundle.main.url(forAuxiliaryExecutable: "mobilerig-iphone")?.path }

    public init(id: String, devicectl: String, helper: String, renderer: AVSampleBufferVideoRenderer) {
        (self.id, self.devicectl, self.helper, self.renderer) = (id, devicectl, helper, renderer)
        (snapshots, publishTo) = AsyncStream.makeStream(bufferingPolicy: .bufferingNewest(1))
        // No logs from an iPhone yet.
        logs = AsyncStream { $0.finish() }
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
            (decoder, shown) = (nil, nil)
            renderer.flush(removingDisplayedImage: true) {}
        }
        while !Task.isCancelled {
            let reason = await session()
            guard !Task.isCancelled else { return }
            snapshot.status = .lost(reason: reason)
            snapshot.isOpen = false
            try? await Task.sleep(for: .seconds(3))
        }
    }

    /// One run of the program. What it said last, if it ends.
    private func session() async -> String? {
        if case .lost = snapshot.status {} else { snapshot.status = .connecting }
        guard let phone = try? await Devicectl.iPhones(devicectl).first(where: { $0.id == id }) else { return nil }
        if let problem = phone.problem { return "\(problem). This window keeps trying." }

        let (process, input, output, errors) = (Process(), Pipe(), Pipe(), Pipe())
        process.executableURL = URL(filePath: helper)
        process.arguments = [phone.device]
        (process.standardInput, process.standardOutput, process.standardError) = (input, output, errors)
        // A program that has ended must fail the write, not end the app.
        _ = fcntl(input.fileHandleForWriting.fileDescriptor, F_SETNOSIGPIPE, 1)

        // Its sentences are for the person; its other lines are only progress.
        let said = Mutex<String?>(nil)
        errors.fileHandleForReading.readabilityHandler = { [weak self] handle in
            let data = handle.availableData
            guard !data.isEmpty else { return handle.readabilityHandler = nil }
            for line in String(decoding: data, as: UTF8.self).split(whereSeparator: \.isNewline) {
                guard line.hasPrefix("mobilerig-iphone"), let colon = line.firstIndex(of: ":"), line.hasSuffix(".") else { continue }
                let words = line[line.index(after: colon)...].trimmingCharacters(in: .whitespaces)
                    .replacingOccurrences(of: "iPhone", with: phone.kind)
                // A notice is about the picture still up, so it is never why it ended.
                if !line.hasPrefix("mobilerig-iphone notice:") { said.withLock { $0 = words } }
                Task { await self?.tell(words) }
            }
        }
        do { try process.run() } catch { return "This app has no iPhone helper. Update the app." }
        commands = input.fileHandleForWriting
        // A reason stays up while the next try is under way.
        if case .lost = snapshot.status {} else { snapshot.status = .waiting }
        snapshot.isOpen = true
        // Closing its input lets it tell the phone to stop; one still setting up is ended after a second.
        let end: @Sendable () -> Void = {
            try? input.fileHandleForWriting.close()
            Task.detached {
                try? await Task.sleep(for: .seconds(1))
                if process.isRunning { process.terminate() }
            }
        }
        defer {
            errors.fileHandleForReading.readabilityHandler = nil
            end()
            (commands, decoder, isDown) = (nil, nil, false)
            generation += 1
        }

        var video = ScrcpyVideo()
        let pipe = output.fileHandleForReading
        await withTaskCancellationHandler {
            // Read one piece at a time: a slow decoder holds the program up instead of queueing.
            while let piece = await Self.read(pipe), !Task.isCancelled {
                guard let items = try? video.push(piece) else { break }
                for item in items { take(item) }
            }
        } onCancel: {
            end()
        }
        // Its last words can still be on the way.
        try? await Task.sleep(for: .milliseconds(100))
        if let words = said.withLock({ $0 }) { return words }
        guard !process.isRunning, process.terminationReason == .uncaughtSignal else { return nil }
        return "The \(phone.kind) helper stopped unexpectedly. It may not work with this Xcode."
    }

    /// While the picture is up, a sentence is a notice over it.
    private func tell(_ words: String) {
        guard snapshot.status == .streaming else { return }
        snapshot.notice = .init(id: (snapshot.notice?.id ?? 0) + 1, isError: true, text: words)
    }

    @concurrent private static func read(_ pipe: FileHandle) async -> Data? {
        await withCheckedContinuation { read in
            DispatchQueue.global(qos: .userInteractive).async {
                let data = pipe.availableData
                read.resume(returning: data.isEmpty ? nil : data)
            }
        }
    }

    private func take(_ item: ScrcpyVideo.Item) {
        switch item {
        case .size(let width, let height):
            screen = CGSize(width: width, height: height)
        case .config(let bytes):
            let sets = AccessUnit(annexB: bytes)
            guard let sps = sets.sps, let pps = sets.pps, let format = VideoDecoder.format(sps: sps, pps: pps), format != decoder?.format
            else { return }
            generation += 1
            decoder = try? VideoDecoder(format: format)
        case .frame(let bytes):
            let unit = AccessUnit(annexB: bytes)
            guard let decoder, !unit.lengthPrefixed.isEmpty else { return }
            let mine = generation
            try? decoder.decode(unit) { [queue] picture in
                // Handed over once and not touched again by VideoToolbox.
                nonisolated(unsafe) let picture = picture
                queue.async { self.assumeIsolated { $0.decoded(picture, generation: mine) } }
            }
        }
    }

    private func decoded(_ picture: CVPixelBuffer?, generation: Int) {
        guard generation == self.generation, let picture else { return }
        let size = CGSize(width: CVPixelBufferGetWidth(picture), height: CVPixelBufferGetHeight(picture))
        let visible = Self.visible(screen, in: size)
        if visible != size {
            CVBufferSetAttachment(picture, kCVImageBufferCleanApertureKey, [
                kCVImageBufferCleanApertureWidthKey: visible.width,
                kCVImageBufferCleanApertureHeightKey: visible.height,
                kCVImageBufferCleanApertureHorizontalOffsetKey: (visible.width - size.width) / 2,
                kCVImageBufferCleanApertureVerticalOffsetKey: (visible.height - size.height) / 2,
            ] as CFDictionary, .shouldNotPropagate)
        }
        guard let sample = StreamEngine.sample(showing: picture) else { return }
        if renderer.status == .failed || !renderer.isReadyForMoreMediaData { renderer.flush() }
        renderer.enqueue(sample)
        shown = picture
        drawn += 1
        snapshot.pictureSize = visible
        snapshot.status = .streaming
    }

    /// The stream pads the screen at its right and bottom by a few pixels.
    static func visible(_ screen: CGSize, in picture: CGSize) -> CGSize {
        let (wide, high) = (picture.width - screen.width, picture.height - screen.height)
        return screen.width > 0 && (0..<64).contains(wide) && (0..<64).contains(high) ? screen : picture
    }

    // MARK: Input

    public nonisolated func send(_ message: ControlMessage) {
        queue.async { self.assumeIsolated { $0.write(message) } }
    }

    private func write(_ message: ControlMessage) {
        let line: String
        switch message {
        case .touch(let x, let y, let down):
            guard down || isDown else { return }
            let phase = !down ? "u" : isDown ? "m" : "d"
            isDown = down
            line = "t \(phase) \(min(1, max(0, x))) \(min(1, max(0, y)))"
        case .key("GoHome"): line = "h"
        case .key("AppSwitch"): line = "s"
        case .key(let key):
            if key.unicodeScalars.count == 1, let scalar = key.unicodeScalars.first {
                line = "c \(scalar.value)"
            } else {
                line = "n \(key)"
            }
        case .rotate, .ping, .posture, .select:
            return
        }
        try? commands?.write(contentsOf: Data("\(line)\n".utf8))
    }

    private var size: CGSize? { snapshot.pictureSize == .zero ? nil : snapshot.pictureSize }

    public func screenshot() -> CGImage? {
        guard let shown, let size else { return nil }
        var image: CGImage?
        VTCreateCGImageFromCVPixelBuffer(shown, options: nil, imageOut: &image)
        return image?.cropping(to: CGRect(origin: .zero, size: size))
    }

    public func thumbnail(height: Int) async -> CGImage? {
        guard let shown, let size else { return nil }
        nonisolated(unsafe) let picture = shown
        return await StreamEngine.shrink(picture, to: height, showing: size)
    }
}
