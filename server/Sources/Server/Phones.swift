// Android phones on the rig's USB, driven through our own program on the phone (native/mobilerig-android), which
// adb starts and nothing installs. Its bytes are in docs/PROTOCOL.md.
import CryptoKit
import Darwin
import Foundation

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

// MARK: What a phone is told

/// Messages to the program on the phone, big-endian. The app has the same for a phone on Wi-Fi.
enum PhoneMessage {
    enum Phase: UInt8 { case down = 0, move, up }

    private static func short(_ value: Int) -> [UInt8] { [UInt8(truncatingIfNeeded: value >> 8), UInt8(truncatingIfNeeded: value)] }

    /// `x` and `y` are fractions of the screen, so a turn on the way can't put them outside it.
    static func touch(_ phase: Phase, finger: Int, x: Double, y: Double) -> Data {
        func part(_ value: Double) -> [UInt8] { short(Int((min(1, max(0, value)) * 65535).rounded())) }
        return Data([1, phase.rawValue, UInt8(clamping: finger)] + part(x) + part(y))
    }

    static func key(down: Bool, _ code: Int) -> Data { Data([2, down ? 1 : 0] + short(code)) }

    static func text(_ text: String) -> Data {
        let bytes = [UInt8](text.cut(to: 300).utf8)
        return Data([3] + short(bytes.count) + bytes)
    }

    /// Said for each picture that has arrived, so the phone knows when the link is slow and sends less.
    static let gotPicture = Data([4])

    /// Android keycodes for the app's named keys; anything else printable is typed as text.
    static let keycodes = [
        "GoBack": 4, "GoHome": 3, "AppSwitch": 187, "Enter": 66, "Backspace": 67, "Delete": 112, "Tab": 61,
        "Escape": 111, "ArrowUp": 19, "ArrowDown": 20, "ArrowLeft": 21, "ArrowRight": 22,
    ]

    static let program = "/data/local/tmp/mobilerig-android.jar"

    /// The shell line that starts the program. Every value here is ours, not a user's.
    static func start(_ name: String) -> String { "CLASSPATH=\(program) app_process / io.github.mks01.mobilerig.Main \(name)" }

    /// A new one each time: a program from before may still be ending.
    static func newName() -> String { "mobilerig_" + String(format: "%016llx", UInt64.random(in: .min ... .max)) }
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

/// One phone being mirrored, over an adb forward on the rig's loopback: its video in, input out.
private final class PhoneSession: @unchecked Sendable {
    private let adb: String
    private let serial: String
    private let port: Int
    private let program: Child
    private let link: Loopback
    private let first: Data
    private let input = DispatchQueue(label: "mobilerig.phone", qos: .userInteractive)
    /// Its own, since a key holds the other up. One byte each, so the two can't mix.
    private let answers = DispatchQueue(label: "mobilerig.phone.answers", qos: .userInteractive)
    private let lock = NSLock()
    private var down: Set<Int> = []
    private var closed = false

    init?(adb: String, serial: String, jar: String) {
        (self.adb, self.serial) = (adb, serial)
        let name = PhoneMessage.newName()
        guard Adb.run(adb, serial, ["push", jar, PhoneMessage.program]).ok else { return nil }
        let forwarded = Adb.run(adb, serial, ["forward", "tcp:0", "localabstract:\(name)"])
        guard let port = Int(forwarded.text.trimmingCharacters(in: .whitespaces)), port > 0 else { return nil }
        self.port = port
        func unforward() { _ = Adb.run(adb, serial, ["forward", "--remove", "tcp:\(port)"], timeout: 10) }
        guard let program = try? Child([adb, "-s", serial, "shell", PhoneMessage.start(name)]) else {
            unforward()
            return nil
        }
        // The forward accepts at once, even before the phone listens: a socket that closes without a byte
        // means "not ready yet", so try again.
        var link: Loopback?
        var first = Data()
        for _ in 0..<100 where link == nil {
            if let socket = Loopback(port: port), let bytes = socket.read() {
                (link, first) = (socket, bytes)
            } else {
                Thread.sleep(forTimeInterval: 0.1)
            }
        }
        guard let link else {
            program.signalGroup(SIGKILL)
            unforward()
            return nil
        }
        (self.program, self.link, self.first) = (program, link, first)
    }

    func start(frame: @escaping @Sendable (EncodedFrame) -> Void, failed: @escaping @Sendable (String) -> Void) {
        Thread.detachNewThread { [self] in
            var parser = PacketParser()
            var chunk: Data? = first
            do {
                while let piece = chunk {
                    try autoreleasepool {
                        for f in try parser.push(piece) {
                            answers.async { [link] in link.write(PhoneMessage.gotPicture) }
                            frame(f)
                        }
                        chunk = link.read()
                    }
                }
                if !lock.withLock({ closed }) { failed("the phone stopped sending its screen") }
            } catch {
                failed((error as? PacketParser.Broken)?.words ?? "the phone's screen could not be read")
            }
        }
    }

    func touch(id: Int, x: Double, y: Double, isDown: Bool) {
        let phase: PhoneMessage.Phase = lock.withLock {
            guard isDown else {
                down.remove(id)
                return .up
            }
            return down.insert(id).inserted ? .down : .move
        }
        input.async { [link] in link.write(PhoneMessage.touch(phase, finger: id, x: x, y: y)) }
    }

    func key(_ key: String) {
        input.async { [link] in
            if let code = PhoneMessage.keycodes[key] {
                // Samsung's nav layer can drop a down/up pair with one timestamp: hold ~50 ms.
                link.write(PhoneMessage.key(down: true, code))
                Thread.sleep(forTimeInterval: 0.05)
                link.write(PhoneMessage.key(down: false, code))
            } else if key.count == 1 {
                link.write(PhoneMessage.text(key))
            }
        }
    }

    func close() {
        let first = lock.withLock {
            defer { closed = true }
            return !closed
        }
        guard first else { return }
        // The program sees the end, puts the phone's own setting back and stops; adb goes after it.
        link.stop()
        DispatchQueue.global().async { [adb, serial, port, program] in
            if program.wait(3) == nil { program.signalGroup(SIGKILL) }
            _ = Adb.run(adb, serial, ["forward", "--remove", "tcp:\(port)"], timeout: 10)
        }
    }
}

// MARK: The manager

public final class UsbDevices: DeviceManager, @unchecked Sendable {
    private let adb: String
    private let jar: String
    private let lock = NSLock()
    private var facts: [String: (api: Int?, abi: String?)] = [:]

    public init(sdk: String, jar: String) {
        (adb, self.jar) = ("\(sdk)/platform-tools/adb", jar)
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

    public func boot(_: String, whole _: Bool) -> ActionResult { .fail("A plugged-in phone is already on. Open it from the list.") }
    public func stop(_: String) -> ActionResult { .fail("Unplug the phone to disconnect it.") }

    public func open(_ id: String) throws -> DeviceSession? {
        guard let p = find(id), p.state == "device" else { return nil }
        guard FileManager.default.fileExists(atPath: jar) else {
            throw OpenError("The rig has no phone program. Press Check every step again on the rig.")
        }
        guard let session = PhoneSession(adb: adb, serial: p.serial, jar: jar) else {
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
