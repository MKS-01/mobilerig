import CoreVideo
import Foundation
import IOSurface
import SimBridge

// `mobilerigd sim <udid>`: a process of its own, so a change in Apple's private frameworks ends one stream
// and not the server.

func note(_ text: String) {
    FileHandle.standardError.write(Data("mobilerig-sim: \(text)\n".utf8))
}

private func die(_ text: String) -> Never {
    note(text)
    exit(1)
}

private func writeAll(_ data: Data) {
    data.withUnsafeBytes { raw in
        var at = 0
        while at < raw.count {
            let n = write(STDOUT_FILENO, raw.baseAddress! + at, raw.count - at)
            if n < 0 && errno == EINTR { continue }
            if n <= 0 { exit(0) }  // nobody is reading any more
            at += n
        }
    }
}

/// The whole of `mobilerigd sim`: this simulator's screen on stdout, its input from stdin.
public func mirrorSimulator(udid: String, developerDir: String, box: Int) -> Never {
    signal(SIGPIPE, SIG_IGN)
    do {
        let sim = try LSSimulator.openUDID(udid, developerDir: developerDir)
        let mirror = Mirror(sim: sim, box: box, bitrate: 8_000_000)
        withExtendedLifetime(mirror) { mirror.run() }
    } catch {
        // Only our own words: CoreSimulator's can carry paths.
        let e = error as NSError
        die(e.domain == "mobilerig" ? e.localizedDescription : "\(e.domain) error \(e.code)")
    }
}

/// One simulator's screen on stdout and its input from stdin, until stdin closes.
/// Video is framed as a phone's is, so mobilerigd reads both with one parser.
private final class Mirror {
    private let sim: LSSimulator
    private let work = DispatchQueue(label: "mobilerig.screen", qos: .userInteractive)
    private let out = DispatchQueue(label: "mobilerig.out", qos: .userInteractive)
    private var encoder: Encoder!
    /// The last picture of each built-in screen; a foldable has two, and the one that is off is black.
    private var pictures: [Int: CVPixelBuffer] = [:]
    private var shown = 0
    private var dirty = false
    /// While the link is full nothing is encoded; the newest picture goes once it is not.
    private var isHeld = false
    private var missed = false
    private var lastEncode = DispatchTime(uptimeNanoseconds: 0)
    private var repeats = 0
    private var turns = 0
    /// What iOS last reported: followed when it changes, so it doesn't undo a turn that an app ignored.
    private var reported = 0
    /// iOS turns before it lights the other screen, so a turn waits this out: the old screen would show sideways.
    private var foldEnds = DispatchTime(uptimeNanoseconds: 0)
    private let input = DispatchQueue(label: "mobilerig.input", qos: .userInteractive)

    init(sim: LSSimulator, box: Int, bitrate: Int) {
        self.sim = sim
        writeAll(VideoKind.start)
        encoder = Encoder(box: box, bitrate: bitrate) { [out] packet in
            // Blocks when mobilerigd falls behind, which makes the encoder skip pictures.
            out.sync { writeAll(packet.framed) }
        }
    }

    func run() -> Never {
        sim.start(
            on: work,
            onSurface: { [weak self] screen, surface in
                guard let self else { return }
                var made: Unmanaged<CVPixelBuffer>?
                CVPixelBufferCreateWithIOSurface(
                    nil, unsafeBitCast(surface, to: IOSurfaceRef.self), nil, &made)
                self.pictures[screen] = made?.takeRetainedValue()
                self.changed(screen)
            },
            onDamage: { [weak self] screen in self?.changed(screen) })

        // A still screen repeats: five times fast, then at 2 fps to spare the rig.
        let idle = DispatchSource.makeTimerSource(queue: work)
        idle.schedule(deadline: .now() + 0.1, repeating: 0.05)
        idle.setEventHandler { [weak self] in
            guard let self else { return }
            self.followFold()
            let turned = Mirror.turns(for: self.sim.uiOrientation)
            if turned != self.reported, .now() > self.foldEnds {
                (self.reported, self.turns) = (turned, turned)
                self.mark()
            } else if DispatchTime.now().uptimeNanoseconds - self.lastEncode.uptimeNanoseconds
                > (self.repeats < 5 ? 95_000_000 : 495_000_000)
            {
                self.repeats += 1
                self.mark(still: true)
            }
        }
        idle.resume()

        Thread.detachNewThread { [weak self] in
            while let line = readLine() {
                // Not behind the touches: each of those takes a while, and the picture waits for this.
                if line.hasPrefix("q ") { self?.tune(line) } else { self?.input.async { self?.command(line) } }
            }
            exit(0)  // mobilerigd closed the session, or went away
        }
        withExtendedLifetime(idle) { dispatchMain() }
    }

    private func changed(_ screen: Int) {
        if screen != shown { followFold() }
        if screen == shown { mark() }
    }

    /// iOS lights the other screen when the hinge moves; nothing in the framework says which one is lit.
    private func followFold() {
        guard sim.screens > 1, let now = pictures[shown], isBlack(now),
            let lit = pictures.first(where: { $0.key != shown && !isBlack($0.value) })?.key
        else { return }
        shown = lit
        sim.shown = lit
        reported = Mirror.turns(for: sim.uiOrientation)
        turns = reported
        mark()
    }

    /// Several changes waiting together become one picture.
    private func mark(still: Bool = false) {
        if !still { repeats = 0 }
        guard !dirty else { return }
        dirty = true
        work.async { [weak self] in
            guard let self else { return }
            self.dirty = false
            guard !self.isHeld else {
                self.missed = true
                return
            }
            guard let picture = self.pictures[self.shown] else { return }
            self.lastEncode = .now()
            autoreleasepool { self.encoder.encode(picture, quarterTurns: self.turns) }
        }
    }

    /// The panel stays portrait when the device turns; this many clockwise turns right it.
    static func turns(for orientation: Int) -> Int {
        switch orientation {
        case 2: return 2
        case 3: return 1
        case 4: return 3
        default: return 0
        }
    }

    // One checked command a line: `t d|m|u x y` (fractions), `k usage shift`, `h` Home, `s` app
    // switcher, `r portrait|landscape`, `f closed|half|open`, `q bitrate key held regular-keys`.
    private func command(_ line: String) {
        let w = line.split(separator: " ")
        switch w.first {
        case "t" where w.count == 4:
            guard let x = Double(w[2]), let y = Double(w[3]), (0...1).contains(x),
                (0...1).contains(y)
            else { return }
            let p = panel(x, y)
            sim.touch(w[1] == "d" ? .down : w[1] == "u" ? .up : .move, x: p.0, y: p.1)
        case "k" where w.count == 3:
            guard let usage = UInt32(w[1]), usage < 256 else { return }
            let shift = w[2] == "1"
            if shift { sim.keyUsage(225, down: true) }
            sim.keyUsage(usage, down: true)
            sim.keyUsage(usage, down: false)
            if shift { sim.keyUsage(225, down: false) }
        case "h": home()
        case "s":
            home()
            usleep(120_000)
            home()
        case "r" where w.count == 2:
            let orientation = w[1] == "landscape" ? 3 : 1
            guard sim.setDeviceOrientation(UInt32(orientation)) else { return note("the simulator did not take the rotation") }
            // The picture turns even when the app doesn't, as in Apple's Simulator, if iOS has reported
            // nothing new by then. A foldable's inner screen is a quarter turn from its cover.
            work.async {
                let before = self.reported
                self.work.asyncAfter(deadline: .now() + 0.8) {
                    guard self.reported == before else { return }
                    self.turns = (Mirror.turns(for: orientation) + (self.shown > 0 ? 1 : 0)) % 4
                    self.mark()
                }
            }
        case "f" where w.count == 2:
            guard let degrees = ["closed": 0.0, "half": 90, "open": 180][w[1]] else { return }
            work.async { self.foldEnds = .now() + 0.8 }
            if !sim.setHinge(degrees) { note("the simulator did not take the fold") }
        default: return
        }
    }

    private func tune(_ line: String) {
        let w = line.split(separator: " ")
        guard w.count == 5, let bitrate = Int(w[1]), (Pace.least...Pace.most).contains(bitrate) else { return }
        let key = w[2] == "1"
        let tuning = Tuning(bitrate: bitrate, isHeld: w[3] == "1", hasRegularKeys: w[4] == "1")
        work.async {
            self.encoder.tune(tuning, key: key)
            self.isHeld = tuning.isHeld
            guard key || (self.missed && !self.isHeld) else { return }
            self.missed = false
            self.mark(still: true)
        }
    }

    private func home() {
        sim.homeDown(true)
        usleep(40_000)
        sim.homeDown(false)
    }

    /// A point on the upright picture, back on the portrait panel.
    private func panel(_ x: Double, _ y: Double) -> (Double, Double) {
        switch work.sync(execute: { turns }) {
        case 1: return (y, 1 - x)
        case 2: return (1 - x, 1 - y)
        case 3: return (1 - y, x)
        default: return (x, y)
        }
    }
}

/// Every eighth row is enough: no text or icon is thinner. Stops at the first pixel with any colour.
func isBlack(_ picture: CVPixelBuffer) -> Bool {
    guard CVPixelBufferGetPixelFormatType(picture) == kCVPixelFormatType_32BGRA,
        CVPixelBufferLockBaseAddress(picture, .readOnly) == kCVReturnSuccess
    else { return false }
    defer { CVPixelBufferUnlockBaseAddress(picture, .readOnly) }
    guard let base = CVPixelBufferGetBaseAddress(picture) else { return false }
    let (width, row) = (CVPixelBufferGetWidth(picture), CVPixelBufferGetBytesPerRow(picture))
    for y in stride(from: 0, to: CVPixelBufferGetHeight(picture), by: 8) {
        let pixels = (base + y * row).assumingMemoryBound(to: UInt32.self)
        for x in 0..<width where pixels[x] & 0x00ff_ffff != 0 { return false }
    }
    return true
}

// MARK: The server's end

/// The pipe to one `mobilerigd sim`. Its commands go in order on a queue of its own.
final class MirrorLink: @unchecked Sendable {
    private let child: Child
    private let queue = DispatchQueue(label: "mobilerig.sim", qos: .userInteractive)
    private let lock = NSLock()
    private var input = SimulatorInput()
    private var open = true

    init(_ child: Child) { self.child = child }

    func send(_ line: String) {
        queue.async { [self] in
            guard lock.withLock({ open }) else { return }
            try? child.write(Data("\(line)\n".utf8))
        }
    }

    func touch(id: Int, x: Double, y: Double, pressed: Bool) {
        if let line = lock.withLock({ input.touch(id: id, x: x, y: y, pressed: pressed) }) { send(line) }
    }

    func start(frame: @escaping @Sendable (EncodedFrame) -> Void, failed: @escaping @Sendable (String) -> Void) {
        Thread.detachNewThread { [self] in
            var parser = PacketParser()
            var lines = Lines()
            var why = ""
            var broken: String?
            child.pump { isError, bytes in
                if isError {
                    lines.push(bytes) { why = $0 }
                } else if broken == nil {
                    do {
                        for f in try parser.push(bytes) { frame(f) }
                    } catch {
                        broken = (error as? PacketParser.Broken)?.words ?? "the simulator's screen could not be read"
                        child.signalGroup(SIGKILL)
                    }
                }
            }
            lines.flush { why = $0 }
            guard lock.withLock({ open }) else { return }
            let said = why.replacingOccurrences(of: "mobilerig-sim: ", with: "").cut(to: 200)
            failed(broken ?? (said.isEmpty ? "the simulator's screen closed" : said))
        }
    }

    func close() {
        lock.withLock { open = false }
        // The mirror leaves when its input closes; one that hangs is ended.
        queue.async { [child] in child.closeInput() }
        DispatchQueue.global().asyncAfter(deadline: .now() + 2) { [child] in child.signal(SIGKILL) }
    }
}
