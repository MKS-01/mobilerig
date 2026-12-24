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
/// Video uses scrcpy's framing, so mobilerigd reads a simulator and a phone with one parser.
private final class Mirror {
    private let sim: LSSimulator
    private let work = DispatchQueue(label: "mobilerig.screen", qos: .userInteractive)
    private let out = DispatchQueue(label: "mobilerig.out", qos: .userInteractive)
    private var encoder: Encoder!
    private var picture: CVPixelBuffer?
    private var dirty = false
    private var lastEncode = DispatchTime(uptimeNanoseconds: 0)
    private var repeats = 0
    private var turns = 0
    private let input = DispatchQueue(label: "mobilerig.input", qos: .userInteractive)

    init(sim: LSSimulator, box: Int, bitrate: Int) {
        self.sim = sim
        writeAll(Data([0x68, 0x32, 0x36, 0x34]))  // "h264"
        encoder = Encoder(box: box, bitrate: bitrate) { [out] packet in
            // Blocks when mobilerigd falls behind, which makes the encoder skip pictures.
            out.sync { writeAll(packet.framed) }
        }
    }

    func run() -> Never {
        sim.start(
            on: work,
            onSurface: { [weak self] surface in
                guard let self else { return }
                var made: Unmanaged<CVPixelBuffer>?
                CVPixelBufferCreateWithIOSurface(
                    nil, unsafeBitCast(surface, to: IOSurfaceRef.self), nil, &made)
                self.picture = made?.takeRetainedValue()
                self.mark()
            },
            onDamage: { [weak self] in self?.mark() })

        // A still screen repeats: five times fast, then at 2 fps to spare the rig.
        let idle = DispatchSource.makeTimerSource(queue: work)
        idle.schedule(deadline: .now() + 0.1, repeating: 0.05)
        idle.setEventHandler { [weak self] in
            guard let self else { return }
            let turned = Mirror.turns(for: self.sim.uiOrientation)
            if turned != self.turns {
                self.turns = turned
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
            while let line = readLine() { self?.input.async { self?.command(line) } }
            exit(0)  // mobilerigd closed the session, or went away
        }
        withExtendedLifetime(idle) { dispatchMain() }
    }

    /// Several changes waiting together become one picture.
    private func mark(still: Bool = false) {
        if !still { repeats = 0 }
        guard !dirty else { return }
        dirty = true
        work.async { [weak self] in
            guard let self else { return }
            self.dirty = false
            guard let picture = self.picture else { return }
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
    // switcher, `r portrait|landscape`.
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
            if !sim.setDeviceOrientation(w[1] == "landscape" ? 3 : 1) {
                note("the simulator did not take the rotation")
            }
        default: return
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
