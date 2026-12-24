// What can be added to this rig, and the work of adding it.
import CryptoKit
import Foundation

/// A model a device can be made as.
public struct Model: Encodable, Sendable {
    public enum Family: String, Encodable, Sendable { case phone, foldable, tablet }
    public var id: String
    public var name: String
    public var platform: Device.Platform
    public var family: Family
    /// The ids of the systems it can run.
    public var systems: [String]
    /// What it takes while it runs, about.
    public var memBytes: Int
}

/// A version of Android or iOS.
public struct System: Encodable, Sendable {
    public var id: String
    public var name: String
    public var platform: Device.Platform
    /// Set when it has to be downloaded first.
    public var downloadBytes: Int?
    /// What a device with it takes on disk once it has booted, about.
    public var diskBytes: Int
}

public struct Catalog: Encodable, Sendable {
    /// Newest first.
    public var models: [Model] = []
    public var systems: [System] = []
    public var freeBytes = 0
    /// Google's list did not load, so only the Android versions already here are in it.
    public var isPartial: Bool?
    public init() {}
}

/// What a Mac asks to be made: a model and a system from the catalog, and a name.
public struct NewDevice: Equatable, Sendable {
    public var model: String
    public var system: String
    public var name: String

    /// The body of the request: exactly these three keys.
    init?(request body: Data) {
        guard let object = (try? JSONSerialization.jsonObject(with: body)) as? [String: Any],
            Set(object.keys) == ["model", "system", "name"], let model = object["model"] as? String,
            let system = object["system"] as? String, let name = object["name"] as? String
        else { return nil }
        self.init(model: model, system: system, name: name)
    }

    public init?(model: String, system: String, name: String) {
        // Ids are looked up in the catalog too, and nothing else reaches a tool.
        guard matches(model, #/[A-Za-z0-9][A-Za-z0-9._\-]{0,127}/#), matches(system, #/[A-Za-z0-9][A-Za-z0-9._\-]{0,127}/#),
            Name.isTitle(name)
        else { return nil }
        (self.model, self.system, self.name) = (model, system, name)
    }

    var platform: Device.Platform { system.hasPrefix("android-") ? .android : .ios }

    /// For the audit log: the model and the system, never the name a person typed.
    var auditTarget: String {
        let short = { (id: String) in id.replacing(#/^com\.apple\.CoreSimulator\.Sim(DeviceType|Runtime)\./#, with: "") }
        return "\(short(model)) with \(short(system))"
    }
}

extension Name {
    /// A device's own name. It becomes a tool's argument and a line of an ini file: no line break, no "=", and it
    /// can't start as an option does.
    static func isTitle(_ text: String) -> Bool {
        text.utf16.count <= 40 && matches(text, #/[\p{L}\p{N}][\p{L}\p{M}\p{N} ._()'’\-]*/#) && text.last != " "
    }
}

/// What a device keeps on the disk, asked before it is deleted.
public struct Belongings: Encodable, Sendable {
    /// Nil when it could not be measured, which is not the same as nothing.
    public var bytes: Int?
    /// Names this very device. A delete carries it, since a name can pass to another device in between.
    public var key: String
    /// A system that goes too, as no other device uses it.
    public var system: String?
    /// The other Macs showing it now.
    public var openOn: [String] = []
}

/// One device being made: how far it is, and whether it is still wanted.
public final class Making: @unchecked Sendable {
    private let lock = NSLock()
    private var canceled = false
    private let report: @Sendable (_ done: Int?, _ total: Int?) -> Void

    public init(report: @escaping @Sendable (_ done: Int?, _ total: Int?) -> Void = { _, _ in }) { self.report = report }

    public var isCanceled: Bool { lock.withLock { canceled } }
    public func cancel() { lock.withLock { canceled = true } }
    /// While it downloads; nil once that is over.
    func downloaded(_ done: Int?, of total: Int?) { report(done, total) }
}

func freeDisk(_ path: String) -> Int {
    let attributes = try? FileManager.default.attributesOfFileSystem(forPath: path)
    return (attributes?[.systemFreeSize] as? NSNumber)?.intValue ?? 0
}

/// What a folder takes on the disk. Files with holes count for what they hold, as `du` has it.
func diskUse(_ path: String) -> Int? {
    let said = Child.run(["/usr/bin/du", "-sk", path], timeout: 20).text
    return Int(said.prefix { $0.isNumber }).flatMap { $0 > 0 ? $0 * 1024 : nil }
}

func gigabytes(_ bytes: Int) -> String { "\((Double(bytes) / 1e8).rounded() / 10) GB" }

/// A short name for one device that says nothing about it.
func identityKey(_ text: String) -> String {
    SHA256.hash(data: Data(text.utf8)).prefix(8).map { String(format: "%02x", $0) }.joined()
}

// MARK: Devices being added

/// One device on its way, for the Macs' lists.
struct Addition: Encodable, Sendable {
    enum Phase: String, Encodable { case waiting, downloading, creating, failed }
    let id: Int
    let name: String
    let platform: Device.Platform
    /// As asked for, so a Mac can ask again.
    let model: String
    let system: String
    var phase = Phase.waiting
    var doneBytes: Int?
    var totalBytes: Int?
    var error: String?
}

/// Makes devices one at a time for each platform: a long Android download holds up no simulator.
final class Additions: @unchecked Sendable {
    private static let most = 8
    private let lock = NSLock()
    private var all: [Addition] = []
    private var makings: [Int: Making] = [:]
    private var last = 0
    private let queues: [Device.Platform: DispatchQueue] = [
        .android: DispatchQueue(label: "mobilerig.add.android"), .ios: DispatchQueue(label: "mobilerig.add.ios"),
    ]

    var list: [Addition] { lock.withLock { all } }

    /// False when too many are waiting. `work` runs later; what it answers is given to `ended`.
    func add(
        _ new: NewDevice, _ work: @escaping @Sendable (Making) -> ActionResult, ended: @escaping @Sendable (ActionResult) -> Void
    ) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        guard makings.count < Self.most else { return false }
        last += 1
        let id = last
        let making = Making { [weak self] done, total in
            self?.change(id) {
                ($0.doneBytes, $0.totalBytes) = (done, total)
                $0.phase = total == nil ? .creating : .downloading
            }
        }
        makings[id] = making
        all.append(Addition(id: id, name: new.name, platform: new.platform, model: new.model, system: new.system))
        // Old failures nobody dismissed make way.
        while all.count > 2 * Self.most, let old = all.firstIndex(where: { $0.phase == .failed }) { all.remove(at: old) }
        queues[new.platform]!.async { [self] in
            change(id) { $0.phase = .creating }
            let result = making.isCanceled ? .fail("Canceled.") : work(making)
            lock.withLock {
                makings[id] = nil
                if result.ok || making.isCanceled { all.removeAll { $0.id == id } }
            }
            change(id) {
                ($0.phase, $0.error) = (.failed, result.text.cut(to: 300))
                ($0.doneBytes, $0.totalBytes) = (nil, nil)
            }
            ended(result)
        }
        return true
    }

    private func change(_ id: Int, _ edit: (inout Addition) -> Void) {
        lock.withLock { if let i = all.firstIndex(where: { $0.id == id }) { edit(&all[i]) } }
    }

    /// Stops one, or takes a failed one off the list. False when there is none.
    func remove(_ id: Int) -> Bool {
        lock.withLock {
            guard all.contains(where: { $0.id == id }) else { return false }
            makings[id]?.cancel()
            all.removeAll { $0.id == id }
            return true
        }
    }

    /// The rig was paused.
    func cancelAll() {
        lock.withLock {
            for making in makings.values { making.cancel() }
            all.removeAll { makings[$0.id] != nil }
        }
    }
}

/// Held while devices are made or deleted. A file, so `mobilerigd devices`, run at the rig, waits for the server too.
struct ChangeLock: Sendable {
    let path: String

    func hold<T>(_ work: () -> T) -> T {
        let fd = open(path, O_WRONLY | O_CREAT, 0o600)
        defer { if fd >= 0 { close(fd) } }
        while fd >= 0, flock(fd, LOCK_EX) != 0, errno == EINTR {}
        return work()
    }

    /// Only if nobody holds it now.
    func holdIfFree(_ work: () -> Void) {
        let fd = open(path, O_WRONLY | O_CREAT, 0o600)
        guard fd >= 0 else { return }
        defer { close(fd) }
        if flock(fd, LOCK_EX | LOCK_NB) == 0 { work() }
    }
}
