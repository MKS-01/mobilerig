// adb's way for an Android device to reach this Mac's loopback as its own localhost, for the ports a tunnel has open.
import Foundation

/// What was set on each device, so that only what is ours is taken off again.
final class Reverses: @unchecked Sendable {
    /// A restarted adb or a replugged phone loses them without a word, so they are asked for again.
    private static let againSeconds = 30.0

    private struct Entry {
        /// Another tool set the same one first, such as the project's own run command.
        var isOurs: Bool
        var asked: Date
    }

    private let lock = NSLock()
    private var set: [String: [Int: Entry]] = [:]

    var isEmpty: Bool { lock.withLock { set.values.allSatisfy(\.isEmpty) } }

    /// Brings the devices that are up in line with `ports`. A key names one run of a device: one that restarted is new.
    func settle(_ adb: String, _ devices: [(key: String, serial: String)], _ ports: Set<Int>) {
        lock.withLock { set = set.filter { key, _ in devices.contains { $0.key == key } } }
        // At once, so a device that hangs holds up no other.
        DispatchQueue.concurrentPerform(iterations: devices.count) { i in
            let (key, serial) = devices[i]
            for (port, entry) in lock.withLock({ set[key] ?? [:] }) where !ports.contains(port) {
                if entry.isOurs { _ = Adb.run(adb, serial, ["reverse", "--remove", "tcp:\(port)"], timeout: 10) }
                lock.withLock { set[key]?[port] = nil }
            }
            for port in ports {
                let known = lock.withLock { set[key]?[port] }
                if let known, Date().timeIntervalSince(known.asked) < Self.againSeconds { continue }
                let r = Adb.run(adb, serial, ["reverse", "--no-rebind", "tcp:\(port)", "tcp:\(port)"], timeout: 10)
                guard r.ok || r.text.contains("rebind") else { continue }
                lock.withLock { set[key, default: [:]][port] = Entry(isOurs: r.ok || known?.isOurs == true, asked: Date()) }
            }
        }
    }
}
