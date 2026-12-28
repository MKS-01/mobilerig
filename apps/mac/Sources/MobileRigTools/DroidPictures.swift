import AVFoundation
import Darwin
import MobileRigSetup
import MobileRigStream
import Synchronization
import VideoToolbox

/// The screen of one app in droidsim: `DroidScreen`, loaded into it, puts pictures into memory this shares with it, and
/// touches and keys go back over a socket. What comes from there is the app's word, so it is checked here.
public final class DroidPictures: Sendable {
    /// The profile is always the phone's: 1080 x 2400, or on its side.
    static let pictureBytes = 1080 * 2400 * 4
    /// In whole pages: macOS rounds the memory up to those, and the app takes a third of it for one slot.
    static let slotBytes = (pictureBytes + 16383) / 16384 * 16384
    static let slots = 3

    /// Written once, before it is handed over, and only read from then on.
    struct Picture: @unchecked Sendable {
        let buffer: CVPixelBuffer
        let number: Int
    }

    private struct State {
        var latest: Picture?
        var link: Int32 = -1
        var hasEnded = false
        var viewer: (@Sendable () -> Void)?
    }

    private let state = Mutex(State())
    private nonisolated(unsafe) let memory: UnsafeMutableRawPointer
    let name: String
    let socket: String

    /// `hz`: how often this Mac's display can show a new picture.
    public init(hz: Int) throws {
        let id = UUID().uuidString.prefix(8).lowercased()
        name = "/mobilerig-\(id)"
        socket = (QuickRun.realPath(NSTemporaryDirectory()) ?? "/private/tmp") + "/mobilerig-\(id).s"
        self.hz = hz
        let file = Self.create(name)
        defer { close(file) }
        let bytes = Self.slotBytes * Self.slots
        // macOS lets this be sized once, so the app can't cut it short under us.
        guard file >= 0, ftruncate(file, off_t(bytes)) == 0, let map = mmap(nil, bytes, PROT_READ | PROT_WRITE, MAP_SHARED, file, 0), map != MAP_FAILED
        else { throw Shell.Failure("The app's screen could not be made.") }
        memory = map
        let waiting = try Self.listener(at: socket)
        Thread.detachNewThread { [self] in serve(waiting) }
    }

    private let hz: Int

    deinit { munmap(memory, Self.slotBytes * Self.slots) }

    var environment: [String] {
        ["MOBILERIG_SCREEN_MEMORY=\(name)", "MOBILERIG_SCREEN_SOCKET=\(socket)", "MOBILERIG_SCREEN_HZ=\(hz)"]
    }

    /// `shm_open` takes a variable number of arguments, which Swift can't call by its name. On Apple silicon those go on
    /// the stack, so it is called with enough of them in registers to reach it.
    private static func create(_ name: String) -> Int32 {
        typealias Open = @convention(c) (UnsafePointer<CChar>, Int32, Int, Int, Int, Int, Int, Int, Int) -> Int32
        guard let found = dlsym(UnsafeMutableRawPointer(bitPattern: -2), "shm_open") else { return -1 }
        return unsafeBitCast(found, to: Open.self)(name, O_RDWR | O_CREAT | O_EXCL, 0, 0, 0, 0, 0, 0, 0o600)
    }

    private static func listener(at path: String) throws -> Int32 {
        var address = sockaddr_un()
        guard path.utf8.count < MemoryLayout.size(ofValue: address.sun_path) else { throw Shell.Failure("The app's screen could not be made.") }
        address.sun_family = sa_family_t(AF_UNIX)
        withUnsafeMutableBytes(of: &address.sun_path) { $0.copyBytes(from: path.utf8) }
        let waiting = Darwin.socket(AF_UNIX, SOCK_STREAM, 0)
        let bound = withUnsafePointer(to: &address) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { bind(waiting, $0, socklen_t(MemoryLayout<sockaddr_un>.size)) }
        }
        guard bound == 0, chmod(path, 0o600) == 0, listen(waiting, 1) == 0 else {
            close(waiting)
            throw Shell.Failure("The app's screen could not be made.")
        }
        return waiting
    }

    // MARK: Pictures

    private func serve(_ waiting: Int32) {
        // Until the app connects, or the run ends without it. Once only: `apksim` opens its screen once.
        var ready = pollfd(fd: waiting, events: Int16(POLLIN), revents: 0)
        while poll(&ready, 1, 200) == 0 { if state.withLock({ $0.hasEnded }) { break } }
        let link = state.withLock { $0.hasEnded } ? -1 : accept(waiting, nil, nil)
        close(waiting)
        unlink(socket)
        shm_unlink(name)
        guard link >= 0 else { return end() }
        var on: Int32 = 1
        setsockopt(link, SOL_SOCKET, SO_NOSIGPIPE, &on, 4)
        state.withLock { $0.link = link }
        var pool: CVPixelBufferPool?, size = (0, 0), number = 0
        var bytes = [UInt8](repeating: 0, count: 16 * 64), have = 0
        while true {
            let n = bytes.withUnsafeMutableBytes { read(link, $0.baseAddress! + have, $0.count - have) }
            if n < 0, errno == EINTR { continue }
            if n <= 0 { break }
            have += n
            let whole = have / 16
            guard whole > 0 else { continue }
            // Only the newest: the ones before it are being written over.
            let last = bytes.withUnsafeBytes { all in (0..<4).map { Int(all.loadUnaligned(fromByteOffset: (whole - 1) * 16 + $0 * 4, as: Int32.self)) } }
            bytes.withUnsafeMutableBytes { $0.baseAddress!.copyMemory(from: $0.baseAddress! + whole * 16, byteCount: have - whole * 16) }
            have -= whole * 16
            guard let (slot, w, h) = Self.picture(last) else { break }
            if size != (w, h) {
                let wanted: [CFString: Any] = [
                    kCVPixelBufferPixelFormatTypeKey: kCVPixelFormatType_32BGRA, kCVPixelBufferWidthKey: w, kCVPixelBufferHeightKey: h,
                    kCVPixelBufferIOSurfacePropertiesKey: [CFString: Any](),
                ]
                pool = nil
                CVPixelBufferPoolCreate(nil, nil, wanted as CFDictionary, &pool)
                size = (w, h)
            }
            var made: CVPixelBuffer?
            guard let pool, CVPixelBufferPoolCreatePixelBuffer(nil, pool, &made) == kCVReturnSuccess, let picture = made else { continue }
            copy(slot, w, h, into: picture)
            number += 1
            let new = Picture(buffer: picture, number: number)
            let viewer = state.withLock { state in
                state.latest = new
                return state.viewer
            }
            viewer?()
        }
        end()
        close(link)
    }

    /// What the app says of a picture, or nil when it can't be one.
    static func picture(_ said: [Int]) -> (slot: Int, w: Int, h: Int)? {
        guard said.count == 4, said[0] == 1, (0..<slots).contains(said[1]), (1...4096).contains(said[2]), (1...4096).contains(said[3]),
            said[2] * said[3] * 4 <= pictureBytes
        else { return nil }
        return (said[1], said[2], said[3])
    }

    private func copy(_ slot: Int, _ w: Int, _ h: Int, into picture: CVPixelBuffer) {
        CVPixelBufferLockBaseAddress(picture, [])
        defer { CVPixelBufferUnlockBaseAddress(picture, []) }
        guard let to = CVPixelBufferGetBaseAddress(picture) else { return }
        let from = memory + slot * Self.slotBytes, row = CVPixelBufferGetBytesPerRow(picture)
        if row == w * 4 {
            to.copyMemory(from: from, byteCount: w * h * 4)
        } else {
            for y in 0..<h { (to + y * row).copyMemory(from: from + y * w * 4, byteCount: w * 4) }
        }
        Self.blendBars(to, row: row, w: w, h: h)
    }

    /// `apksim` paints the room for the system's bars in slate. A phone shows the app's own colour there, so its nearest pixel's is used.
    static func blendBars(_ picture: UnsafeMutableRawPointer, row: Int, w: Int, h: Int) {
        func colour(_ y: Int) -> UInt32 { picture.load(fromByteOffset: y * row, as: UInt32.self) }
        for (rows, slate) in [(Array(0..<h), 0xff26_3238 as UInt32), ((0..<h).reversed(), 0xff37_474f)] {
            guard colour(rows[0]) == slate, let app = rows.prefix(200).first(where: { colour($0) != slate }) else { continue }
            var fill = colour(app)
            for y in rows.prefix(while: { $0 != app }) { memset_pattern4(picture + y * row, &fill, w * 4) }
        }
    }

    /// The run is over, or the app closed its end.
    func end() {
        let viewer = state.withLock { state in
            (state.hasEnded, state.link) = (true, -1)
            return state.viewer
        }
        viewer?()
    }

    var hasEnded: Bool { state.withLock { $0.hasEnded } }
    var latest: Picture? { state.withLock { $0.latest } }
    func watch(_ viewer: (@Sendable () -> Void)?) { state.withLock { $0.viewer = viewer } }

    // MARK: Input

    enum Input: Int32 { case down = 1, move, up, keyDown, keyUp, text }

    func send(_ input: Input, _ a: Int = 0, _ b: Int = 0, _ c: Int = 0, text: String = "") {
        var bytes = [UInt8](repeating: 0, count: 48)
        bytes.withUnsafeMutableBytes { all in
            for (at, value) in [input.rawValue, Int32(a), Int32(b), Int32(c)].enumerated() { all.storeBytes(of: value, toByteOffset: at * 4, as: Int32.self) }
            for (at, byte) in text.utf8.prefix(31).enumerated() { all[16 + at] = byte }
        }
        state.withLock { state in
            if state.link >= 0 { _ = Darwin.send(state.link, bytes, 48, MSG_DONTWAIT) }
        }
    }
}

/// One window's view of an app in droidsim, with the same face as a device's stream. Nothing is encoded on the way.
public actor DroidEngine: DeviceStream {
    private nonisolated let queue = DispatchSerialQueue(label: "mobilerig.droidsim", qos: .userInteractive)
    public nonisolated var unownedExecutor: UnownedSerialExecutor { queue.asUnownedSerialExecutor() }
    public nonisolated let snapshots: AsyncStream<StreamSnapshot>
    private let publishTo: AsyncStream<StreamSnapshot>.Continuation
    /// Empty: the app's log comes from its output, also while no window is open.
    public nonisolated let logs: AsyncStream<LogEvent>

    private let pictures: DroidPictures
    private let instance: String
    private let renderer: AVSampleBufferVideoRenderer
    private var snapshot = StreamSnapshot() { didSet { if snapshot != oldValue { publishTo.yield(snapshot) } } }
    private var number = 0
    private var drawn = 0
    private var isDown = false

    public init(_ pictures: DroidPictures, app file: URL, renderer: AVSampleBufferVideoRenderer) {
        (self.pictures, self.renderer) = (pictures, renderer)
        instance = QuickRun.instance(of: QuickRun.realPath(file.path) ?? file.path)
        (snapshots, publishTo) = AsyncStream.makeStream(bufferingPolicy: .bufferingNewest(1))
        logs = AsyncStream { $0.finish() }
    }

    public func run() async {
        snapshot.status = .waiting
        snapshot.isOpen = true
        pictures.watch { [weak self, queue] in queue.async { self?.assumeIsolated { $0.show() } } }
        show()
        while !Task.isCancelled, !pictures.hasEnded {
            try? await Task.sleep(for: .seconds(1))
            (snapshot.fps, drawn) = (drawn, 0)
        }
        pictures.watch(nil)
        publishTo.finish()
        renderer.flush(removingDisplayedImage: true) {}
    }

    private func show() {
        guard let new = pictures.latest, new.number != number, let sample = StreamEngine.sample(showing: new.buffer) else { return }
        if renderer.status == .failed || !renderer.isReadyForMoreMediaData { renderer.flush() }
        renderer.enqueue(sample)
        number = new.number
        drawn += 1
        snapshot.pictureSize = CGSize(width: CVPixelBufferGetWidth(new.buffer), height: CVPixelBufferGetHeight(new.buffer))
        snapshot.status = .streaming
    }

    public nonisolated func send(_ message: ControlMessage) { queue.async { self.assumeIsolated { $0.write(message) } } }

    private func write(_ message: ControlMessage) {
        switch message {
        case .touch(let x, let y, let down):
            guard down || isDown else { return }
            let size = snapshot.pictureSize
            pictures.send(!down ? .up : isDown ? .move : .down, Int(x * (size.width - 1)), Int(y * (size.height - 1)))
            isDown = down
        case .key(let key):
            if let (symbol, scancode) = Self.keys[key] {
                pictures.send(.keyDown, symbol, scancode)
                pictures.send(.keyUp, symbol, scancode)
            } else if key == "GoBack" {
                ask("back")
            } else if key.count == 1 {
                pictures.send(.text, text: key)
            }
        case .rotate(let to): ask("rotate \(to == .landscape ? 90 : 0)")
        case .ping, .posture, .select, .seen, .refresh, .logs: break
        }
    }

    /// SDL's symbol and scancode.
    static let keys: [String: (Int, Int)] = [
        "Enter": (13, 40), "Escape": (27, 41), "Backspace": (8, 42), "Tab": (9, 43), "Delete": (127, 76),
        "Home": (0x4000_004a, 74), "End": (0x4000_004d, 77), "PageUp": (0x4000_004b, 75), "PageDown": (0x4000_004e, 78),
        "ArrowRight": (0x4000_004f, 79), "ArrowLeft": (0x4000_0050, 80), "ArrowDown": (0x4000_0051, 81), "ArrowUp": (0x4000_0052, 82),
    ]

    /// What `apksim` takes only on its own control socket.
    private func ask(_ command: String) {
        let path = URL.homeDirectory.appending(path: ".apksim/run/\(instance)/control.sock").path
        Task.detached { _ = try? await Shell.run("/usr/bin/nc", ["-U", "-w", "2", path], input: command + "\n") }
    }

    public func screenshot() -> CGImage? {
        guard let picture = pictures.latest?.buffer else { return nil }
        var image: CGImage?
        VTCreateCGImageFromCVPixelBuffer(picture, options: nil, imageOut: &image)
        return image
    }
}
