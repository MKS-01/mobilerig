// The device port: the server talks to every platform through this. Nothing boots on its own; a device
// runs only after boot(). Every call may block its caller and nobody else.
import Foundation

/// Where this server's devices are. Set once at the start, before anything listens: one process serves one place.
public enum Place {
    nonisolated(unsafe) public static var isThisMac = false

    /// The rig's words, for a Mac that is its own rig.
    static func words(_ text: String) -> String { isThisMac ? onThisMac(text) : text }

    static func onThisMac(_ text: String) -> String {
        [
            ("Press Check again in Settings on the rig.", "Check that Xcode and Android Studio are set up."),
            ("Xcode on the rig", "Xcode"), ("The rig", "This Mac"), ("This rig", "This Mac"), ("the rig", "this Mac"), ("this rig", "this Mac"),
        ].reduce(text) { $0.replacingOccurrences(of: $1.0, with: $1.1) }
    }
}

public struct ActionResult: Sendable {
    public var ok: Bool
    public var text: String
    public init(ok: Bool, text: String) { (self.ok, self.text) = (ok, Place.words(text)) }
    static func done(_ text: String) -> ActionResult { ActionResult(ok: true, text: text) }
    static func fail(_ text: String) -> ActionResult { ActionResult(ok: false, text: text) }
}

/// A device that could not be opened, in words safe to show the user (no paths, no serials).
struct OpenError: Error {
    let words: String
    init(_ words: String) { self.words = Place.words(words) }
}

public enum AppAction: String, Sendable { case launch, stop, clear, uninstall }

/// One H.264 access unit, Annex-B. A key frame carries its parameter sets and decodes on its own.
public struct EncodedFrame: Sendable {
    public var key: Bool
    public var annexB: Data
    public init(key: Bool, annexB: Data) { (self.key, self.annexB) = (key, annexB) }
}

public protocol DeviceActions: Sendable {
    func rotate(landscape: Bool) -> ActionResult
    /// Foldables only.
    func posture(_ to: Posture) -> ActionResult
    func openURL(_ url: String) -> ActionResult
    func app(_ action: AppAction, _ package: String) -> ActionResult
    /// Opens an app afresh with a recipe's `launch`. With none it is `app(.launch)`.
    func launch(_ package: String, with words: [String]) -> ActionResult
}

extension DeviceActions {
    public func posture(_: Posture) -> ActionResult { ActionResult(ok: false, text: "This device does not fold.") }
}

/// One running device opened for viewing. Frames and log lines arrive on the adapter's own threads.
public struct DeviceSession: Sendable {
    /// Starts the picture. `failed` says why it stopped by itself.
    public var start:
        @Sendable (_ frame: @escaping @Sendable (EncodedFrame) -> Void, _ failed: @escaping @Sendable (String) -> Void) -> Void
    /// Reads the log, its last lines first, until what it returns is called. Nil when there is none to read.
    public var log: @Sendable (_ line: @escaping @Sendable (LogLine) -> Void) -> (@Sendable () -> Void)?
    public var touch: @Sendable (_ id: Int, _ x: Double, _ y: Double, _ down: Bool) -> Void
    public var key: @Sendable (String) -> Void
    public var actions: any DeviceActions
    public var close: @Sendable () -> Void
    /// Sets how the picture is made, and asks for a key frame now. Nil where the picture is made elsewhere.
    public var tune: (@Sendable (_ tuning: Tuning, _ key: Bool) -> Void)?

    public init(
        start: @escaping @Sendable (
            _ frame: @escaping @Sendable (EncodedFrame) -> Void, _ failed: @escaping @Sendable (String) -> Void
        ) -> Void,
        log: @escaping @Sendable (_ line: @escaping @Sendable (LogLine) -> Void) -> (@Sendable () -> Void)?,
        touch: @escaping @Sendable (Int, Double, Double, Bool) -> Void, key: @escaping @Sendable (String) -> Void,
        actions: any DeviceActions, close: @escaping @Sendable () -> Void,
        tune: (@Sendable (Tuning, Bool) -> Void)? = nil
    ) {
        (self.start, self.log, self.touch, self.key, self.actions, self.close, self.tune) = (start, log, touch, key, actions, close, tune)
    }
}

public protocol DeviceManager: Sendable {
    func list() -> [Device]
    /// Each device's configured RAM, and what it holds now when it runs.
    func memory() -> [DeviceMemory]
    /// One row per device running here, for the Activity page (no stream figures).
    func workloads() -> [Workload]
    /// Starts booting and returns at once; list() shows "booting" until it is ready. `whole` boots a
    /// simulator with all of iOS; anything else has one way to boot.
    func boot(_ id: String, whole: Bool) -> ActionResult
    func stop(_ id: String) -> ActionResult
    /// Nil when the device is not running.
    func open(_ id: String) throws -> DeviceSession?
    /// Installs an app already written to a private file on the rig.
    func install(_ id: String, path: String) -> ActionResult
    /// What can be made here.
    func catalog() -> Catalog
    /// Makes a device and returns when it is there: minutes, when its Android has to be downloaded first.
    func create(_ new: NewDevice, _ making: Making) -> ActionResult
    /// What a delete would take; nil for a device that can't be deleted.
    func belongings(_ id: String) -> Belongings?
    /// Stops the device if it runs, then deletes it and its data, if `key` is still its own. Returns when it is gone.
    func delete(_ id: String, key: String) -> ActionResult
    /// Makes these ports of this Mac's loopback the devices' own, and no others. Asked often: it does only what changed.
    func reach(_ ports: Set<Int>)
}

extension DeviceManager {
    /// A simulator shares this Mac's loopback as it is.
    public func reach(_: Set<Int>) {}
    public func catalog() -> Catalog { Catalog() }
    public func create(_: NewDevice, _: Making) -> ActionResult { .fail("This rig can't make that device.") }
    public func belongings(_: String) -> Belongings? { nil }
    public func delete(_: String, key _: String) -> ActionResult { .fail("That is a real device. It can't be deleted.") }
}

/// Several managers as one list. Each but the first owns the ids that start with its prefix
/// ("usb-", "ios-"). They are asked at the same time, so a slow one holds up no other.
public struct CombinedDevices: DeviceManager {
    let base: (any DeviceManager)?
    let byPrefix: [(String, any DeviceManager)]

    public init(_ base: (any DeviceManager)?, _ byPrefix: [(String, any DeviceManager)] = []) {
        (self.base, self.byPrefix) = (base, byPrefix)
    }

    private func gather<T: Sendable>(_ ask: @escaping @Sendable (any DeviceManager) -> [T]) -> [T] {
        let managers = (base.map { [$0] } ?? []) + byPrefix.map(\.1)
        let lock = NSLock()
        var answers = [[T]](repeating: [], count: managers.count)
        DispatchQueue.concurrentPerform(iterations: managers.count) { i in
            let answer = ask(managers[i])
            lock.withLock { answers[i] = answer }
        }
        return answers.flatMap { $0 }
    }

    private func owner(_ id: String) -> (any DeviceManager)? {
        byPrefix.first { id.hasPrefix($0.0) }?.1 ?? base
    }

    private var none: ActionResult { .fail("This rig has no device manager.") }

    public func list() -> [Device] { gather { $0.list() } }
    public func memory() -> [DeviceMemory] { gather { $0.memory() } }
    public func workloads() -> [Workload] { gather { $0.workloads() } }
    public func boot(_ id: String, whole: Bool) -> ActionResult { owner(id)?.boot(id, whole: whole) ?? none }
    public func stop(_ id: String) -> ActionResult { owner(id)?.stop(id) ?? none }
    public func open(_ id: String) throws -> DeviceSession? { try owner(id)?.open(id) }
    public func install(_ id: String, path: String) -> ActionResult { owner(id)?.install(id, path: path) ?? none }
    public func catalog() -> Catalog {
        gather { [$0.catalog()] }.reduce(into: Catalog()) { all, one in
            all.models += one.models
            all.systems += one.systems
            all.freeBytes = max(all.freeBytes, one.freeBytes)
            if one.isPartial == true { all.isPartial = true }
        }
    }
    public func create(_ new: NewDevice, _ making: Making) -> ActionResult {
        owner(new.platform == .ios ? "ios-" : "")?.create(new, making) ?? none
    }
    public func belongings(_ id: String) -> Belongings? { owner(id)?.belongings(id) }
    public func delete(_ id: String, key: String) -> ActionResult { owner(id)?.delete(id, key: key) ?? none }
    public func reach(_ ports: Set<Int>) {
        let _: [Int] = gather {
            $0.reach(ports)
            return []
        }
    }
}

/// An APK or a zipped .app is a zip: refuse anything else before a tool sees it.
func looksLikeZip(_ head: Data) -> Bool { head.starts(with: [0x50, 0x4B, 0x03, 0x04]) }

/// Waits for `check` to hold, asking every two seconds.
func waitFor(_ seconds: TimeInterval, every: TimeInterval = 2, _ check: () -> Bool) -> Bool {
    let end = Date() + seconds
    while Date() < end {
        if check() { return true }
        Thread.sleep(forTimeInterval: every)
    }
    return false
}
