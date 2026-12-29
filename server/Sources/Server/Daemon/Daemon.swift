// The server: routes, the stream, one feed per watched device, the idle timer and the rig's pause.
// Lock order: daemon, then feed. A frame takes only its feed's lock, and nothing slow runs under either.
import Darwin
import Foundation
import MobileRigShared

/// The most addresses one mobilerigd listens on.
let maxListeners = 4

// MARK: The daemon

public final class Daemon: @unchecked Sendable {
    let o: DaemonOptions
    let lock = NSRecursiveLock()
    let started = Date()
    var listeners: [Listener] = []
    /// Addresses that were not there at the start. Only their timer's queue uses it after that.
    var missing: [String] = []
    /// The Wi-Fi listener, while it is on.
    var radio: (host: String, listener: Listener)?
    private var timers: [DispatchSourceTimer] = []
    var viewers: [ObjectIdentifier: Viewer] = [:]
    var feeds: [String: Feed] = [:]
    var opening: [String: Opening] = [:]
    var actions: [String: Actions] = [:]
    /// The device most recently shown: where a new viewer starts, and what /v1/devices calls active.
    var lastAvd: String?
    /// What each pinned Mac calls itself. Shown on screens, never written to a log.
    var macNames: [String: String] = [:]
    var heard: [String: Date] = [:]
    /// When each device was last used. One seen running for the first time counts from then.
    var lastUsed: [String: Date] = [:]
    var warnedAt: [String: Date] = [:]
    /// Devices with an install under way: in use however long it takes.
    var busy: [String: Int] = [:]
    /// The newest build whose leftovers have been ended.
    var restedAt = 0
    var rested = false
    /// Devices that would not stop, so each is written down once.
    var stuck: Set<String> = []
    let additions = Additions()
    let tunnels = Tunnels()
    var lastState: State?

    var pausedText: String { "\(o.rig) is paused. Resume it on the rig." }
    public var ports: [Int] { lock.withLock { listeners }.map(\.port) }
    var wirelessPort: Int? { lock.withLock { radio?.listener.port } }

    public init(_ options: DaemonOptions) throws {
        o = options
        var binds: [String] = []
        for bind in o.bind where !binds.contains(bind) { binds.append(bind) }
        guard (1...maxListeners).contains(binds.count) else {
            throw BindError(why: "between 1 and \(maxListeners) bind addresses, got \(binds.count)")
        }
        guard !o.isLocal || binds.allSatisfy({ $0 == Endpoints.Address.loopback }) else {
            throw BindError(why: "a local server listens on \(Endpoints.Address.loopback) only")
        }
        for bind in binds {
            do { try checkBind(bind) } catch let error as BindError where error.isMissing && o.waitsForCable { missing.append(bind) }
        }
        guard o.trust.peers.count <= o.maxMacs else {
            throw BindError(
                why: "\(o.trust.peers.count) Macs are pinned but this rig serves \(o.maxMacs); raise it with --max-macs or unpin one")
        }
        if let file = o.namesFile, let data = FileManager.default.contents(atPath: file),
            let names = (try? JSONSerialization.jsonObject(with: data)) as? [String: String]
        {
            for (peer, name) in names where o.peerNames.contains(peer) { macNames[peer] = String(name.prefix(64)) }
        }
        do {
            for bind in binds where !missing.contains(bind) {
                listeners.append(
                    try Listener(host: bind, port: o.port, trust: o.trust) { [weak self] connection in self?.serve(connection) })
            }
        } catch {
            // One address that can't be bound must not leave the others listening.
            for listener in listeners { listener.stop() }
            throw error
        }
        // Each on a queue of its own: a slow shutdown must not hold up the pause or the log.
        every(0.1) { $0.flush() }
        every(30) { $0.sweep() }
        every(2) { $0.settle() }
        every(2) { $0.followWireless() }
        every(2) { $0.o.devices?.manager.reach($0.tunnels.ports) }
        if !missing.isEmpty { every(2) { $0.followCable() } }
        noteState()
    }

    private func every(_ seconds: TimeInterval, _ work: @escaping (Daemon) -> Void) {
        let timer = DispatchSource.makeTimerSource(queue: DispatchQueue(label: "mobilerig.timer"))
        timer.schedule(deadline: .now() + seconds, repeating: seconds)
        timer.setEventHandler { [weak self] in
            if let self { work(self) }
        }
        timer.resume()
        timers.append(timer)
    }

    public func stop() {
        // Their downloads are processes of their own, which would go on alone.
        additions.cancelAll()
        for timer in timers { timer.cancel() }
        tunnels.closeAll("mobilerigd is stopping")
        o.builds?.git?.closeAll("mobilerigd is stopping")
        for listener in lock.withLock({ listeners }) { listener.stop() }
        lock.withLock { radio }?.listener.stop()
        for feed in lock.withLock({ Array(feeds.values) }) { close(feed) }
    }

    private func flush() {
        for feed in lock.withLock({ Array(feeds.values) }) { feed.flush() }
    }
}
