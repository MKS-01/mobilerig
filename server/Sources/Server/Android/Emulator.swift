// An emulator's screen and input over its loopback gRPC (emulator_controller.proto, in the SDK), with the
// few protobuf messages written out here. Pictures are encoded in this process: nothing is piped.
import CCurl
import CoreVideo
import Foundation
import MobileRigShared

// MARK: Protobuf

struct Proto {
    var data = Data()

    mutating func varint(_ value: UInt64) {
        var v = value
        while v > 0x7F {
            data.append(UInt8(v & 0x7F) | 0x80)
            v >>= 7
        }
        data.append(UInt8(v))
    }
    /// A zero is the default and is left out.
    mutating func int(_ field: Int, _ value: Int) {
        guard value != 0 else { return }
        varint(UInt64(field << 3))
        varint(UInt64(bitPattern: Int64(value)))
    }
    mutating func bytes(_ field: Int, _ value: Data) {
        varint(UInt64(field << 3 | 2))
        varint(UInt64(value.count))
        data.append(value)
    }
    mutating func message(_ field: Int, _ build: (inout Proto) -> Void) {
        var inner = Proto()
        build(&inner)
        bytes(field, inner.data)
    }
    static func make(_ build: (inout Proto) -> Void) -> Data {
        var p = Proto()
        build(&p)
        return p.data
    }

    /// Walks a message's fields: a varint comes as `number`, a length-delimited one as `range`.
    static func read(_ bytes: UnsafeRawBufferPointer, _ field: (_ number: Int, _ value: Int, _ range: Range<Int>?) -> Void) {
        var at = 0
        func varint() -> Int? {
            var value: UInt64 = 0, shift: UInt64 = 0
            while at < bytes.count, shift < 64 {
                let byte = bytes[at]
                at += 1
                value |= UInt64(byte & 0x7F) << shift
                if byte & 0x80 == 0 { return Int(truncatingIfNeeded: value) }
                shift += 7
            }
            return nil
        }
        while at < bytes.count, let tag = varint() {
            switch tag & 7 {
            case 0:
                guard let value = varint() else { return }
                field(tag >> 3, value, nil)
            case 1: at += 8
            case 2:
                guard let length = varint(), length >= 0, length <= bytes.count - at else { return }
                field(tag >> 3, 0, at..<at + length)
                at += length
            case 5: at += 4
            default: return
            }
        }
    }
}

/// One raw RGB888 picture, still inside the message it came in.
struct Picture {
    var width = 0
    var height = 0
    var fold: FoldRegion?
    var message: [UInt8]
    var pixels: Range<Int> = 0..<0

    /// Nil for a message with no whole picture in it.
    init?(_ message: [UInt8]) {
        self.message = message
        var width = 0, height = 0, pixels: Range<Int>?, fold: FoldRegion?
        message.withUnsafeBytes { all in
            Proto.read(all) { number, _, range in
                guard let range else { return }
                if number == 4 { pixels = range }
                guard number == 1 else { return }
                Proto.read(UnsafeRawBufferPointer(rebasing: all[range])) { number, value, inner in
                    if number == 3 { width = value }
                    if number == 4 { height = value }
                    guard number == 7, let inner else { return }
                    var region = FoldRegion(width: 0, height: 0, x: 0, y: 0)
                    Proto.read(UnsafeRawBufferPointer(rebasing: all[range][range.startIndex + inner.lowerBound..<range.startIndex + inner.upperBound])) { number, value, _ in
                        if number == 1 { region.width = value }
                        if number == 2 { region.height = value }
                        if number == 3 { region.x = value }
                        if number == 4 { region.y = value }
                    }
                    if region.width > 0, region.height > 0 { fold = region }
                }
            }
        }
        // Size follows the orientation; only a picture whose bytes don't match it is skipped.
        guard let pixels, width > 0, height > 0, width <= 8192, height <= 8192, pixels.count == width * height * 3
        else { return nil }
        (self.width, self.height, self.pixels, self.fold) = (width, height, pixels, fold)
    }
}

// MARK: The call

/// A loopback gRPC endpoint and its per-boot token. One connection, used by one thread at a time.
final class EmulatorRPC: @unchecked Sendable {
    private let base: String
    private let authorization: String
    private let handle = mobilerig_grpc_open()

    init(port: Int, token: String) {
        base = "http://\(Endpoints.Address.loopback):\(port)/android.emulation.control.EmulatorController/"
        authorization = "authorization: Bearer \(token)"
    }

    deinit { mobilerig_grpc_close(handle) }

    private final class Stream {
        var pending: [UInt8] = []
        var want: Int?
        let message: ([UInt8]) -> Void
        let stop: () -> Bool
        init(message: @escaping ([UInt8]) -> Void, stop: @escaping () -> Bool) { (self.message, self.stop) = (message, stop) }

        /// gRPC's framing: a flag byte and a big-endian length before each message.
        func take(_ bytes: UnsafeBufferPointer<UInt8>) {
            var rest = bytes[...]
            while !rest.isEmpty {
                let target = want ?? 5
                let n = min(target - pending.count, rest.count)
                pending.append(contentsOf: rest.prefix(n))
                rest = rest.dropFirst(n)
                guard pending.count == target else { return }
                if want == nil {
                    let length = pending[1...4].reduce(0) { $0 << 8 | Int($1) }
                    // Far past any picture: 4096 x 4096 RGB is 48 MB.
                    guard length > 0, length <= 64 * 1024 * 1024 else {
                        pending.removeAll(keepingCapacity: true)
                        continue
                    }
                    pending.removeAll(keepingCapacity: true)
                    pending.reserveCapacity(length)
                    want = length
                } else {
                    message(pending)
                    pending = []
                    want = nil
                }
            }
        }
    }

    /// Calls `method`, handing on each reply. A timeout of 0 means none. Returns 0 when all went well.
    @discardableResult
    func call(
        _ method: String, _ request: Data, timeout: Int = 3000, stop: @escaping () -> Bool = { false },
        reply: @escaping ([UInt8]) -> Void = { _ in }
    ) -> Int {
        var framed = Data([0])
        withUnsafeBytes(of: UInt32(request.count).bigEndian) { framed.append(contentsOf: $0) }
        framed.append(request)
        let stream = Stream(message: reply, stop: stop)
        return withExtendedLifetime(stream) {
            framed.withUnsafeBytes { bytes in
                Int(mobilerig_grpc_call(
                    handle, base + method, authorization, bytes.bindMemory(to: UInt8.self).baseAddress, bytes.count, timeout,
                    { bytes, length, context in
                        Unmanaged<Stream>.fromOpaque(context!).takeUnretainedValue()
                            .take(UnsafeBufferPointer(start: bytes, count: length))
                    },
                    { context in Unmanaged<Stream>.fromOpaque(context!).takeUnretainedValue().stop() ? 1 : 0 },
                    Unmanaged.passUnretained(stream).toOpaque()))
            }
        }
    }
}

// MARK: Touches

struct FoldRegion: Equatable {
    var width: Int
    var height: Int
    var x: Int
    var y: Int
}

/// A picture's shape, and where it sits on the panel when a foldable is folded.
struct FrameShape: Equatable {
    var width: Int
    var height: Int
    var fold: FoldRegion?
}

/// A touch at screen fractions to device pixels. The shown screen is the fold region when folded, else
/// the panel; it counts as turned when the picture's shape disagrees with it.
func touchPoint(x: Double, y: Double, frame: FrameShape, panelWidth: Int, panelHeight: Int) -> (x: Int, y: Int) {
    let screen = frame.fold ?? FoldRegion(width: panelWidth, height: panelHeight, x: 0, y: 0)
    let turned = (frame.width > frame.height) != (screen.width > screen.height)
    let w = turned ? screen.height : screen.width
    let h = turned ? screen.width : screen.height
    return (screen.x + Int((x * Double(w - 1)).rounded()), screen.y + Int((y * Double(h - 1)).rounded()))
}

// MARK: Latest only

/// Holds the newest picture only: a busy encoder skips to it, and nothing queues behind it. While the
/// source is quiet the last one is handed out again, for a viewer that fell behind and waits for a key frame.
final class Latest<Value>: @unchecked Sendable {
    private let changed = NSCondition()
    private var newest: Value?
    private var last: Value?
    private var ended = false
    private var isHeld = false

    func put(_ value: Value) {
        changed.lock()
        newest = value
        changed.signal()
        changed.unlock()
    }

    /// Hands the last one out again now.
    func again() {
        changed.lock()
        if newest == nil { newest = last }
        changed.signal()
        changed.unlock()
    }

    /// While held nothing is handed out, and only the newest is kept.
    func hold(_ held: Bool) {
        changed.lock()
        isHeld = held
        changed.signal()
        changed.unlock()
    }

    func end() {
        changed.lock()
        ended = true
        changed.signal()
        changed.unlock()
    }

    /// The next value, the last one again after `idle` seconds of quiet, or nil once ended.
    func next(idle: TimeInterval) -> Value? {
        changed.lock()
        defer { changed.unlock() }
        while true {
            if ended { return nil }
            if !isHeld, let value = newest {
                (last, newest) = (value, nil)
                return value
            }
            if !changed.wait(until: Date() + idle), !isHeld, newest == nil, let last { return ended ? nil : last }
        }
    }
}

// MARK: The screen

/// An emulator's pictures to H.264: one thread takes them off the emulator, one encodes the newest.
/// Both belong to this device alone.
final class EmulatorScreen: @unchecked Sendable {
    private let rpc: EmulatorRPC
    private let box: Int
    private let pictures = Latest<Picture>()
    private let lock = NSLock()
    private var shape: FrameShape
    private var stopped = false
    private var tuning = Tuning(), wantsKey = false

    init(port: Int, token: String, box: Int, panel: FrameShape) {
        rpc = EmulatorRPC(port: port, token: token)
        (self.box, shape) = (box, panel)
    }

    /// The latest picture's shape, so touches land on the screen as it is shown.
    var frameShape: FrameShape { lock.withLock { shape } }
    private var isStopped: Bool { lock.withLock { stopped } }

    func stop() {
        lock.withLock { stopped = true }
        pictures.end()
    }

    func tune(_ tuning: Tuning, key: Bool) {
        lock.withLock { (self.tuning, wantsKey) = (tuning, wantsKey || key) }
        if key { pictures.again() }
        pictures.hold(tuning.isHeld)
    }

    func start(frame: @escaping @Sendable (EncodedFrame) -> Void, failed: @escaping @Sendable (String) -> Void) {
        let capture = Thread {
            // RGB888, scaled by the emulator to fit the box. It sends only when the picture changes.
            let format = Proto.make {
                $0.int(1, 2)
                $0.int(3, self.box)
                $0.int(4, self.box)
            }
            let result = self.rpc.call("streamScreenshot", format, timeout: 0, stop: { self.isStopped }) { message in
                autoreleasepool {
                    guard let picture = Picture(message) else { return }
                    self.lock.withLock { self.shape = FrameShape(width: picture.width, height: picture.height, fold: picture.fold) }
                    self.pictures.put(picture)
                }
            }
            if !self.isStopped { failed("the emulator's screen closed (\(result))") }
            self.pictures.end()
        }
        capture.qualityOfService = .userInteractive
        capture.start()

        let encode = Thread {
            var assembler = FrameAssembler()
            let encoder = Encoder(box: self.box, bitrate: 8_000_000) { packet in
                switch packet {
                case .session: break
                case .config(let data): assembler.configure(data)
                case .frame(let data, let key): frame(assembler.frame(data, key: key))
                }
            }
            let converter = Converter()
            // A still screen is encoded again at 2 fps.
            while let picture = self.pictures.next(idle: 0.5) {
                autoreleasepool {
                    let converted = picture.message.withUnsafeBytes {
                        converter.convert($0.baseAddress! + picture.pixels.lowerBound, width: picture.width, height: picture.height)
                    }
                    guard let converted else { return }
                    let (tuning, key) = self.lock.withLock {
                        defer { self.wantsKey = false }
                        return (self.tuning, self.wantsKey)
                    }
                    encoder.tune(tuning, key: key)
                    encoder.encode(converted, quarterTurns: 0)
                    encoder.drain()
                }
                if let why = encoder.failure {
                    if !self.isStopped { failed(why) }
                    return self.stop()
                }
            }
        }
        encode.qualityOfService = .userInteractive
        encode.start()
    }
}

// MARK: Input

/// Keeps one core busy for a moment as input arrives. macOS slows the processor down between touches, and Android then
/// draws its first picture too late for its next frame: a touch showed about 10 ms later. A simulator gains nothing.
final class Burst: @unchecked Sendable {
    /// Android's drawing, and our own part after it.
    private static let length: UInt64 = 70_000_000
    /// Input closer together than this keeps the processor awake by itself.
    static let quiet: UInt64 = 200_000_000

    private let lock = NSLock()
    private var last: UInt64?

    /// Returns at once. False when input came a moment ago: a drag is one burst, at its start.
    @discardableResult
    func start(at now: UInt64 = DispatchTime.now().uptimeNanoseconds) -> Bool {
        let isDue = lock.withLock {
            defer { last = now }
            return last.map { now > $0 + Self.quiet } ?? true
        }
        guard isDue else { return false }
        let worker = Thread {
            let end = DispatchTime.now().uptimeNanoseconds + Self.length
            while DispatchTime.now().uptimeNanoseconds < end {}
        }
        worker.qualityOfService = .userInteractive
        worker.start()
        return true
    }
}

/// Touches, keys and turns, in order, on a connection of their own. Input is fire-and-forget: a lost
/// tap is better than a queue that replays late.
final class EmulatorInput: @unchecked Sendable {
    private let rpc: EmulatorRPC
    private let queue = DispatchQueue(label: "mobilerig.input", qos: .userInteractive)
    private let panel: FrameShape
    private let shape: @Sendable () -> FrameShape
    private let burst = Burst()

    /// Nil when the emulator does not say how big its screen is.
    static func panel(port: Int, token: String) -> FrameShape? {
        let rpc = EmulatorRPC(port: port, token: token)
        var values: [String: String] = [:]
        // EmulatorStatus.hardwareConfig (5) is a list of entries (1) of key (1) and value (2).
        rpc.call("getStatus", Data(), reply: { message in
            message.withUnsafeBytes { all in
                Proto.read(all) { number, _, range in
                    guard number == 5, let range else { return }
                    let list = UnsafeRawBufferPointer(rebasing: all[range])
                    Proto.read(list) { number, _, range in
                        guard number == 1, let range else { return }
                        let entry = UnsafeRawBufferPointer(rebasing: list[range])
                        var key = "", value = ""
                        Proto.read(entry) { number, _, range in
                            guard let range else { return }
                            let text = String(decoding: UnsafeRawBufferPointer(rebasing: entry[range]), as: UTF8.self)
                            if number == 1 { key = text }
                            if number == 2 { value = text }
                        }
                        values[key] = value
                    }
                }
            }
        })
        guard let width = values["hw.lcd.width"].flatMap({ Int($0) }), let height = values["hw.lcd.height"].flatMap({ Int($0) }),
            width > 0, height > 0
        else { return nil }
        return FrameShape(width: width, height: height)
    }

    init(port: Int, token: String, panel: FrameShape, shape: @escaping @Sendable () -> FrameShape) {
        rpc = EmulatorRPC(port: port, token: token)
        (self.panel, self.shape) = (panel, shape)
    }

    private func send(_ method: String, _ request: Data) {
        burst.start()
        queue.async { [rpc] in
            let result = rpc.call(method, request)
            if result != 0 { FileHandle.standardError.write(Data("emulator input failed (\(result))\n".utf8)) }
        }
    }

    func touch(id: Int, x: Double, y: Double, down: Bool) {
        let at = touchPoint(x: x, y: y, frame: shape(), panelWidth: panel.width, panelHeight: panel.height)
        send("sendTouch", Proto.make {
            $0.message(1) {
                $0.int(1, at.x)
                $0.int(2, at.y)
                $0.int(3, id)
                $0.int(4, down ? 1 : 0)
            }
        })
    }

    /// A web key name: "a", "Enter".
    func key(_ key: String) {
        send("sendKey", Proto.make {
            $0.int(2, 2)  // keypress
            $0.bytes(4, Data(key.utf8))
        })
    }

    /// The ROTATION sensor, in degrees about z: what the emulator's own rotate buttons send.
    func rotate(landscape: Bool) -> Bool {
        var angles = Data()
        for degrees in [Float(0), 0, landscape ? 90 : 0] {
            withUnsafeBytes(of: degrees.bitPattern.littleEndian) { angles.append(contentsOf: $0) }
        }
        let request = Proto.make {
            $0.int(1, 1)
            $0.message(3) { $0.bytes(1, angles) }
        }
        return queue.sync { rpc.call("setPhysicalModel", request) == 0 }
    }

    func posture(_ to: Posture) -> Bool {
        let request = Proto.make { $0.int(3, postureValue(to)) }
        return queue.sync { rpc.call("setPosture", request) == 0 }
    }
}
