// Android phones on the rig's USB, driven through scrcpy-server. Its wire format changes between versions,
// so the version and SHA-256 are pinned here with the parser, and the app's setup refuses any other file.
import CryptoKit
import Darwin
import Foundation

let scrcpyVersion = "5.1"
/// The app's setup installs only a file with these bytes (RigSetup.swift; its test reads this line).
let scrcpySHA256 = "7adb82c9634e015df3b34d7eef44a2a0fde4cd2a5d302a886e438e47f15c1739"

struct UsbPhone {
    var serial: String
    /// adb's word: "device", "unauthorized", "offline".
    var state: String
    var model: String
}

/// A phone's name on the wire. The serial identifies the person's hardware, so it never leaves the rig.
func usbID(_ serial: String) -> String {
    "usb-" + SHA256.hash(data: Data(serial.utf8)).prefix(4).map { String(format: "%02x", $0) }.joined()
}

/// Phones on a cable from `adb devices -l`; emulators and network adb are not ours.
func parseUsbPhones(_ text: String) -> [UsbPhone] {
    text.split(separator: "\n").compactMap { line in
        let trimmed = line.trimmingCharacters(in: .whitespaces)
        guard let m = trimmed.wholeMatch(of: #/(\S+)\s+(device|unauthorized|offline)\b(.*)/#), m.3.contains(#/\busb:/#)
        else { return nil }
        let model = m.3.firstMatch(of: #/\bmodel:(\S+)/#).map { String($0.1).replacingOccurrences(of: "_", with: "-") }
        return UsbPhone(serial: String(m.1), state: String(m.2), model: model ?? "Android phone")
    }
}

// MARK: scrcpy

/// scrcpy's control messages, big-endian.
enum Scrcpy {
    private static func put<T: FixedWidthInteger>(_ value: T, _ data: inout Data) {
        withUnsafeBytes(of: value.bigEndian) { data.append(contentsOf: $0) }
    }

    static func touch(_ action: Int /* 0 down, 1 up, 2 move */, id: Int, x: Int, y: Int, width: Int, height: Int) -> Data {
        var out = Data([2, UInt8(action)])
        put(Int64(id), &out)
        put(Int32(x), &out)
        put(Int32(y), &out)
        put(UInt16(width), &out)
        put(UInt16(height), &out)
        put(UInt16(action == 1 ? 0 : 0xFFFF), &out)  // pressure: 0xffff is 1.0
        out.append(Data(count: 8))  // action button and buttons: none
        return out
    }

    static func keycode(down: Bool, _ code: Int) -> Data {
        var out = Data([0, down ? 0 : 1])
        put(Int32(code), &out)
        out.append(Data(count: 8))  // repeat and meta state
        return out
    }

    static func text(_ text: String) -> Data {
        let bytes = Data(text.cut(to: 300).utf8)
        var out = Data([1])
        put(UInt32(bytes.count), &out)
        return out + bytes
    }

    /// Android keycodes for the app's named keys; anything else printable is typed as text.
    static let keycodes = [
        "GoBack": 4, "GoHome": 3, "AppSwitch": 187, "Enter": 66, "Backspace": 67, "Delete": 112, "Tab": 61,
        "Escape": 111, "ArrowUp": 19, "ArrowDown": 20, "ArrowLeft": 21, "ArrowRight": 22,
    ]

    static let jar = "/data/local/tmp/mobilerig-scrcpy.jar"

    /// The shell line that starts the server on the phone. Every value here is ours, not a user's.
    static func serverCommand(scid: String, box: Int) -> String {
        let options = [
            "scid=\(scid)", "log_level=warn", "audio=false", "video_codec=h264", "max_size=\(box)",
            "video_bit_rate=8000000", "max_fps=60", "tunnel_forward=true",
            "stay_awake=true",  // while on USB; scrcpy restores the setting when it exits
            "show_touches=false", "power_off_on_close=false",
        ]
        return "CLASSPATH=\(jar) app_process / com.genymobile.scrcpy.Server \(scrcpyVersion) \(options.joined(separator: " "))"
    }
}

/// A TCP connection to the rig's own loopback, where adb's forward listens.
private final class Loopback: @unchecked Sendable {
    private let fd: Int32

    init?(port: Int) {
        fd = socket(AF_INET, SOCK_STREAM, 0)
        var address = sockaddr_in()
        address.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        address.sin_family = sa_family_t(AF_INET)
        address.sin_port = UInt16(port).bigEndian
        address.sin_addr.s_addr = inet_addr("127.0.0.1")
        let connected = withUnsafePointer(to: &address) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                Darwin.connect(fd, $0, socklen_t(MemoryLayout<sockaddr_in>.size))
            }
        }
        var on: Int32 = 1
        setsockopt(fd, IPPROTO_TCP, TCP_NODELAY, &on, socklen_t(MemoryLayout<Int32>.size))
        setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &on, socklen_t(MemoryLayout<Int32>.size))
        guard fd >= 0, connected == 0 else { return nil }
    }

    deinit { close(fd) }

    /// Nil once the other end has closed.
    func read() -> Data? {
        var buffer = [UInt8](repeating: 0, count: 64 * 1024)
        let n = Darwin.read(fd, &buffer, buffer.count)
        return n > 0 ? Data(buffer[0..<n]) : nil
    }

    func write(_ data: Data) {
        data.withUnsafeBytes { raw in
            var at = 0
            while at < raw.count {
                let n = Darwin.write(fd, raw.baseAddress! + at, raw.count - at)
                guard n > 0 else { return }
                at += n
            }
        }
    }

    /// Wakes a blocked read; the descriptor is closed when the object goes.
    func stop() { shutdown(fd, SHUT_RDWR) }
}

/// One phone being mirrored, over an adb forward on the rig's loopback.
private final class ScrcpySession: @unchecked Sendable {
    private let adb: String
    private let serial: String
    private let port: Int
    private let server: Child
    private let video: Loopback
    private let control: Loopback
    private let first: Data
    private let input = DispatchQueue(label: "mobilerig.phone", qos: .userInteractive)
    private let lock = NSLock()
    private var screen = (width: 1, height: 1)
    private var down: Set<Int> = []
    private var closed = false

    init?(adb: String, serial: String, jar: String, box: Int) {
        (self.adb, self.serial) = (adb, serial)
        let scid = String(format: "%08x", UInt32.random(in: 0..<0x7FFF_FFFF))
        guard Adb.run(adb, serial, ["push", jar, Scrcpy.jar]).ok else { return nil }
        let forwarded = Adb.run(adb, serial, ["forward", "tcp:0", "localabstract:scrcpy_\(scid)"])
        guard let port = Int(forwarded.text.trimmingCharacters(in: .whitespaces)), port > 0 else { return nil }
        self.port = port
        func unforward() { _ = Adb.run(adb, serial, ["forward", "--remove", "tcp:\(port)"], timeout: 10) }
        guard let server = try? Child([adb, "-s", serial, "shell", Scrcpy.serverCommand(scid: scid, box: box)]) else {
            unforward()
            return nil
        }
        // The forward accepts at once, even before the phone listens: a socket that closes without the
        // dummy byte means "not ready yet", so try again.
        var video: Loopback?
        var first = Data()
        for _ in 0..<40 where video == nil {
            if let socket = Loopback(port: port), let bytes = socket.read() {
                (video, first) = (socket, Data(bytes.dropFirst()))
            } else {
                Thread.sleep(forTimeInterval: 0.25)
            }
        }
        guard let video, let control = Loopback(port: port) else {
            server.signalGroup(SIGKILL)
            unforward()
            return nil
        }
        (self.server, self.video, self.control, self.first) = (server, video, control, first)
    }

    func start(frame: @escaping @Sendable (EncodedFrame) -> Void, failed: @escaping @Sendable (String) -> Void) {
        Thread.detachNewThread { [self] in
            var parser = PacketParser()
            parser.onSession = { [self] width, height in lock.withLock { screen = (width, height) } }
            // The stream opens with the device's name, 64 bytes.
            var skip = 64
            var chunk: Data? = first
            do {
                while let piece = chunk {
                    try autoreleasepool {
                        let cut = min(skip, piece.count)
                        skip -= cut
                        for f in try parser.push(Data(piece.dropFirst(cut))) { frame(f) }
                        chunk = video.read()
                    }
                }
                if !lock.withLock({ closed }) { failed("the phone stopped sending its screen") }
            } catch {
                failed((error as? PacketParser.Broken)?.words ?? "the phone's screen could not be read")
            }
        }
    }

    func touch(id: Int, x: Double, y: Double, isDown: Bool) {
        let message: Data = lock.withLock {
            let px = Int((x * Double(screen.width - 1)).rounded()), py = Int((y * Double(screen.height - 1)).rounded())
            let action = !isDown ? 1 : down.contains(id) ? 2 : 0
            if isDown { down.insert(id) } else { down.remove(id) }
            return Scrcpy.touch(action, id: id, x: px, y: py, width: screen.width, height: screen.height)
        }
        input.async { [control] in control.write(message) }
    }

    func key(_ key: String) {
        input.async { [control] in
            if let code = Scrcpy.keycodes[key] {
                // Samsung's nav layer can drop a down/up pair with one timestamp: hold ~50 ms.
                control.write(Scrcpy.keycode(down: true, code))
                Thread.sleep(forTimeInterval: 0.05)
                control.write(Scrcpy.keycode(down: false, code))
            } else if key.count == 1 {
                control.write(Scrcpy.text(key))
            }
        }
    }

    func close() {
        let first = lock.withLock {
            defer { closed = true }
            return !closed
        }
        guard first else { return }
        video.stop()
        control.stop()
        server.signalGroup(SIGKILL)
        DispatchQueue.global().async { [adb, serial, port] in
            _ = Adb.run(adb, serial, ["forward", "--remove", "tcp:\(port)"], timeout: 10)
        }
    }
}

// MARK: The manager

public final class UsbDevices: DeviceManager, @unchecked Sendable {
    private let adb: String
    private let jar: String
    private let box: Int
    private let lock = NSLock()
    private var facts: [String: (api: Int?, abi: String?)] = [:]

    public init(sdk: String, jar: String, box: Int) {
        (adb, self.jar, self.box) = ("\(sdk)/platform-tools/adb", jar, box)
    }

    private func phones() -> [UsbPhone] {
        guard FileManager.default.isExecutableFile(atPath: adb) else { return [] }
        return parseUsbPhones(Child.run([adb, "devices", "-l"], timeout: 15).text)
    }

    private func find(_ id: String) -> UsbPhone? { phones().first { usbID($0.serial) == id } }

    private func facts(for phone: UsbPhone) -> (api: Int?, abi: String?) {
        if let known = lock.withLock({ facts[phone.serial] }) { return known }
        let api = Adb.run(adb, phone.serial, ["shell", "getprop ro.build.version.sdk"], timeout: 15)
        let abi = Adb.run(adb, phone.serial, ["shell", "getprop ro.product.cpu.abi"], timeout: 15)
        let found = (
            api: api.ok ? Int(api.text).flatMap { $0 > 0 ? $0 : nil } : nil,
            abi: abi.ok && matches(abi.text, #/[\w\-]{1,32}/#) ? abi.text : nil)
        if found.api != nil { lock.withLock { facts[phone.serial] = found } }
        return found
    }

    public func list() -> [Device] {
        phones().map { p in
            let ready = p.state == "device"
            let found = ready ? facts(for: p) : (nil, nil)
            return Device(
                avd: usbID(p.serial), name: p.model, platform: .android, api: found.0, abi: found.1,
                state: ready ? .running : .off, kind: .usb,
                detail: ready
                    ? nil
                    : p.state == "unauthorized"
                        ? "Not authorized: accept USB debugging on the phone" : "Not responding: replug the cable")
        }
    }

    public func memory() -> [DeviceMemory] { [] }

    public func workloads() -> [Workload] {
        phones().filter { $0.state == "device" }.map {
            // The phone does the work; the rig only relays its picture.
            Workload(id: usbID($0.serial), name: $0.model, kind: .usb, state: .connected, memBytes: 0)
        }
    }

    public func boot(_: String) -> ActionResult { .fail("A plugged-in phone is already on. Open it from the list.") }
    public func stop(_: String) -> ActionResult { .fail("Unplug the phone to disconnect it.") }

    public func open(_ id: String) throws -> DeviceSession? {
        guard let p = find(id), p.state == "device" else { return nil }
        guard FileManager.default.fileExists(atPath: jar) else {
            throw OpenError("The rig has no scrcpy-server. Press Check every step again on the rig.")
        }
        guard let session = ScrcpySession(adb: adb, serial: p.serial, jar: jar, box: box) else {
            FileHandle.standardError.write(Data("mobilerigd: could not mirror a phone\n".utf8))
            throw OpenError("Could not start mirroring the phone. Replug it and try again.")
        }
        let (adb, serial) = (self.adb, p.serial)
        let logs = Held<Child>()
        return DeviceSession(
            start: { frame, failed, log in
                session.start(frame: frame, failed: failed)
                logs.set(logcat(adb, serial, line: log))
            },
            touch: { session.touch(id: $0, x: $1, y: $2, isDown: $3) },
            key: { session.key($0) },
            actions: PhoneActions(adb: adb, serial: serial),
            close: {
                session.close()
                logs.end()?.signalGroup(SIGKILL)
            })
    }

    public func install(_ id: String, path: String) -> ActionResult {
        guard let p = find(id), p.state == "device" else { return .fail("That phone is not connected and authorized.") }
        let r = Adb.run(adb, p.serial, ["install", "-r", "-t", path])
        return r.ok ? .done("Installed on the phone.") : Adb.installFailure(r, path: path)
    }
}

private struct PhoneActions: DeviceActions {
    let adb: String
    let serial: String

    func rotate(landscape: Bool) -> ActionResult {
        // Turn auto-rotate off first, or the phone turns straight back.
        _ = Adb.run(adb, serial, ["shell", "settings put system accelerometer_rotation 0"])
        let r = Adb.run(adb, serial, ["shell", "settings put system user_rotation \(landscape ? 1 : 0)"])
        return r.ok ? .done("Rotated to \(landscape ? "landscape" : "portrait"). Auto-rotate is now off on the phone.") : r
    }

    func openURL(_ url: String) -> ActionResult { Adb.open(adb, serial, url: url) }
    func app(_ action: AppAction, _ package: String) -> ActionResult { Adb.app(adb, serial, action, package, word: "phone") }
}
