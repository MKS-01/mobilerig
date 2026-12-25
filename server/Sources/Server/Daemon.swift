// The server: routes, the stream, one feed per watched device, the idle timer and the rig's pause.
// Lock order: daemon, then feed. A frame takes only its feed's lock, and nothing slow runs under either.
import Darwin
import Foundation

/// Past this much unsent data a viewer is lagging: drop, never queue (latency is a feature).
let maxUnsentBytes = 512 * 1024
/// Actions one device may have running or waiting.
private let maxActions = 8
/// Devices that may be opening at once; each has a thread.
private let maxOpening = 8
let logHistory = 500
/// The most addresses one mobilerigd listens on.
let maxListeners = 4
/// A Mac that asked this lately is connected: it asks every 15 s at the slowest.
private let linkedSeconds = 20.0
/// How long before a shutdown the Macs watching are told.
let idleWarningSeconds = 120.0
/// The stream figures on the Activity page cover this long.
private let windowSeconds = 2.0

// MARK: Where it may listen

/// Each address of this Mac and the interface it is on.
func localAddresses() -> [(interface: String, address: String)] {
    var first: UnsafeMutablePointer<ifaddrs>?
    guard getifaddrs(&first) == 0 else { return [] }
    defer { freeifaddrs(first) }
    var out: [(String, String)] = []
    var next = first
    while let entry = next?.pointee {
        next = entry.ifa_next
        guard let address = entry.ifa_addr, [AF_INET, AF_INET6].contains(Int32(address.pointee.sa_family)) else { continue }
        var host = [CChar](repeating: 0, count: Int(NI_MAXHOST))
        guard getnameinfo(address, socklen_t(address.pointee.sa_len), &host, socklen_t(host.count), nil, 0, NI_NUMERICHOST) == 0
        else { continue }
        out.append((String(cString: entry.ifa_name), String(cString: host)))
    }
    return out
}

public struct BindError: LocalizedError {
    let why: String
    /// The address may still come: Thunderbolt has none while the cable is out.
    var isMissing = false
    public var errorDescription: String? { why }
}

/// Only one concrete address of Thunderbolt (a bridge, bridgeN) or loopback: never Wi-Fi, Ethernet or
/// every interface. Network addresses stay out of messages and logs; only the interface is named.
func checkBind(_ bind: String, addresses: [(interface: String, address: String)] = localAddresses()) throws {
    if ["0.0.0.0", "::", "::0", "0:0:0:0:0:0:0:0"].contains(bind) {
        throw BindError(why: "refusing to listen on every interface (\(bind))")
    }
    var four = in_addr(), six = in6_addr()
    guard inet_pton(AF_INET, bind, &four) == 1 || inet_pton(AF_INET6, bind, &six) == 1 else {
        throw BindError(why: "bind must be an IP address")
    }
    guard let owner = addresses.first(where: { $0.address == bind })?.interface else {
        throw BindError(why: "the bind address is not an address of this Mac", isMissing: true)
    }
    guard owner == "lo0" || owner.hasPrefix("bridge") else { throw BindError(why: "the bind address is on \(owner), not Thunderbolt") }
}

// MARK: Options

public struct DaemonOptions {
    public struct Devices {
        public var manager: any DeviceManager
        /// A private folder (0700) for uploads while they install.
        public var uploads: String
        public init(manager: any DeviceManager, uploads: String) { (self.manager, self.uploads) = (manager, uploads) }
    }

    /// Concrete Thunderbolt or loopback addresses to listen on; never a wildcard.
    public var bind: [String]
    public var port: Int
    /// Starts without an address that is not there yet, and listens once it is.
    public var waitsForCable = false
    /// The app's own server for the devices of the Mac it runs on: loopback only, whatever else is asked.
    public var isLocal = false
    public var trust: Trust
    /// Names of the pinned peers, by index: also the names a Mac may sign its requests with.
    public var peerNames: [String]
    /// Callsign shown to the Mac, e.g. rig-alpha. Never the hostname.
    public var rig: String
    public var version: String
    public var maxMacs = defaultMaxMacs
    /// The rig's devices; without them there is nothing to show.
    public var devices: Devices?
    public var builds: BuildQueue?
    public var audit: AuditLog?
    /// Shuts down devices nothing is done on. Asked each time; 0 leaves them running.
    public var idleMinutes: () -> Int = { 0 }
    public var now: () -> Date = { Date() }
    /// Set at the rig: while true nothing runs and nothing new is taken.
    public var paused: () -> Bool = { false }
    /// Set at the rig: while true it also listens on its Wi-Fi address.
    public var wireless: () -> Bool = { false }
    public var wirelessAddress: () -> String? = { nil }
    public var wirelessName: () -> String? = { nil }
    /// Where the rig's own screen reads who is connected and whether a build runs.
    public var stateFile: String?
    /// Where the paired Macs' own names are kept, for the two Macs' screens.
    public var namesFile: String?
    /// This Mac's name in System Settings, for /v1/rig. Never written to a log.
    public var computer: String?
    /// What the stream shows, for /v1/rig.
    public var source = "none"
    public var hostMemory: () -> HostMemory? = readHostMemory
    /// CPU, GPU and power for the Activity page. Without it that part is left out.
    public var sampler: (any Sampler)?

    public init(bind: [String], port: Int, trust: Trust, peerNames: [String], rig: String, version: String) {
        (self.bind, self.port, self.trust) = (bind, port, trust)
        (self.peerNames, self.rig, self.version) = (peerNames, rig, version)
    }
}

// MARK: Viewers and feeds

final class Viewer: @unchecked Sendable {
    let sink: any FrameSink
    /// Which pinned Mac opened it, when it said.
    let by: String?
    /// True until it gets a key frame: inter frames are useless without one. Guarded by its feed.
    var needKey = true
    /// The device it watches. Guarded by the daemon, like the two below.
    var feed: Feed?
    var gone = false
    /// The device asked for last, so a slow open does not undo a later choice.
    var wanted: String?

    /// Only over Wi-Fi.
    let pace: Pace?

    init(_ sink: any FrameSink, by: String?, pace: Pace? = nil) { (self.sink, self.by, self.pace) = (sink, by, pace) }

    /// Sends one frame, or drops it. Returns whether it was sent.
    @discardableResult
    func sendFrame(key: Bool, _ bytes: Data, skipsLate: Bool = true) -> Bool {
        if needKey && !key { return false }
        if sink.waiting > maxUnsentBytes || (skipsLate && pace?.isLate == true) {
            needKey = true
            return false
        }
        pace?.sent()
        sink.send(binary: bytes)
        needKey = false
        return true
    }
}

/// One device's live session, shared by every viewer that chose it.
final class Feed: @unchecked Sendable {
    let avd: String
    let session: DeviceSession
    private let lock = NSLock()
    private var viewers: [Viewer] = []
    /// The frames since the last key frame: a new viewer is caught up from this, not made to wait.
    private var gop: [Data] = []
    private var history: [LogLine] = []
    private var pending: [LogLine] = []
    /// Bytes and time of the frames of the last 2 s, for the Activity page's stream column.
    private var sent: [(at: Date, bytes: Int)] = []
    private var open = true
    private var asked = Tuning()
    private var askedKey = Date.distantPast

    init(avd: String, session: DeviceSession) { (self.avd, self.session) = (avd, session) }

    var isOpen: Bool { lock.withLock { open } }
    var watchers: [Viewer] { lock.withLock { viewers } }

    func start() {
        session.start(
            { [weak self] frame in self?.push(frame) },
            { [weak self] why in self?.failed(why) },
            { [weak self] line in self?.add(line) })
    }

    func push(_ frame: EncodedFrame) {
        let now = Date()
        let bytes = videoMessage(key: frame.key, captureUs: UInt64(now.timeIntervalSince1970 * 1_000_000), data: frame.annexB)
        lock.withLock {
            guard open else { return }
            sent.append((now, frame.annexB.count))
            while let first = sent.first, now.timeIntervalSince(first.at) > windowSeconds { sent.removeFirst() }
            if frame.key { gop = [bytes] } else if !asked.hasRegularKeys { gop = [] } else if !gop.isEmpty { gop.append(bytes) }
            // One Mac alone is held back before the encoder instead, which needs no key frame after.
            let skipsLate = viewers.count > 1 || session.tune == nil
            for viewer in viewers { viewer.sendFrame(key: frame.key, bytes, skipsLate: skipsLate) }
            steer()
        }
    }

    /// A Mac on Wi-Fi has a picture: the next ones follow what its link takes.
    func answered(_ viewer: Viewer) {
        viewer.pace?.answered()
        lock.withLock { steer() }
    }

    /// A Mac on Wi-Fi can't show what comes next without a key frame.
    func refresh(_ viewer: Viewer) {
        lock.withLock {
            guard viewer.pace != nil else { return }
            viewer.needKey = true
            steer()
        }
    }

    /// With the lock held. The picture changes only when every viewer is on Wi-Fi: one on the cable keeps its own.
    private func steer() {
        guard open, let tune = session.tune, viewers.contains(where: { $0.pace != nil }) || asked != Tuning() else { return }
        let paces = viewers.compactMap(\.pace)
        var now = Tuning()
        if !paces.isEmpty, paces.count == viewers.count {
            now = Tuning(bitrate: paces.map(\.rate).min() ?? Pace.most, isHeld: paces.allSatisfy(\.isFull), hasRegularKeys: false)
        }
        let key = viewers.contains { $0.needKey && $0.pace?.isLate != true } && Date().timeIntervalSince(askedKey) > 0.3
        guard key || now != asked else { return }
        if key { askedKey = Date() }
        asked = now
        tune(now, key)
    }

    /// Say so on the page too: a stream that just goes quiet looks like a hang.
    private func failed(_ why: String) {
        FileHandle.standardError.write(Data("mobilerigd: video source stopped: \(why)\n".utf8))
        say(error: true, "The rig stopped sending video for \(avd): \(why)")
    }

    private func add(_ line: LogLine) {
        lock.withLock {
            guard open else { return }
            history.append(line)
            if history.count > logHistory { history.removeFirst(history.count - logHistory) }
            pending.append(line)
        }
    }

    /// Log lines go out in batches, a few times a second.
    func flush() {
        lock.withLock {
            guard !pending.isEmpty else { return }
            let texts = logBatches(pending)
            pending = []
            for viewer in viewers { for text in texts { viewer.sink.send(text: text) } }
        }
    }

    func say(error: Bool, _ words: String) {
        for viewer in watchers { viewer.sink.send(text: Outgoing.notice(error: error, words)) }
    }

    /// Adds a viewer and catches it up, with no frame slipping in between.
    func attach(_ viewer: Viewer) {
        lock.withLock {
            viewer.needKey = true
            viewers.append(viewer)
            viewer.sink.send(text: Outgoing.device(avd))
            // Over Wi-Fi a new key frame is quicker than everything since the last one.
            if session.tune != nil, viewer.pace != nil || !asked.hasRegularKeys {
                askedKey = .distantPast
                steer()
            } else {
                for (i, bytes) in gop.enumerated() { viewer.sendFrame(key: i == 0, bytes) }
            }
            for text in logBatches(history) { viewer.sink.send(text: text) }
        }
    }

    /// Returns how many are left.
    func detach(_ viewer: Viewer) -> Int {
        lock.withLock {
            viewers.removeAll { $0 === viewer }
            steer()
            return viewers.count
        }
    }

    /// Ends the feed and hands back who was watching; nil when it was closed already.
    func end() -> [Viewer]? {
        lock.withLock {
            guard open else { return nil }
            open = false
            defer { viewers = [] }
            return viewers
        }
    }

    var streamFigures: StreamFigures {
        lock.withLock {
            let cutoff = Date() - windowSeconds
            let recent = sent.filter { $0.at >= cutoff }
            func tenth(_ value: Double) -> Double { (value * 10).rounded() / 10 }
            return StreamFigures(
                fps: tenth(Double(recent.count) / windowSeconds),
                mbps: tenth(Double(recent.reduce(0) { $0 + $1.bytes }) * 8 / windowSeconds / 1e6))
        }
    }
}

/// A device's session being opened: whoever asks meanwhile waits for the same one.
private final class Opening: @unchecked Sendable {
    let done = DispatchGroup()
    var result: Result<Feed, OpenError> = .failure(OpenError(""))
    /// Viewers to show it to once it is open.
    var viewers: [Viewer] = []
    /// A request is waiting for it too, so it stays open without a viewer.
    var held = false
}

/// One device's actions, one at a time. Kept by id: reopening must not start another beside a hung one.
private final class Actions: @unchecked Sendable {
    let queue = DispatchQueue(label: "mobilerig.actions", qos: .userInitiated)
    /// Running or waiting. Guarded by the daemon.
    var count = 0
}

// MARK: The daemon

public final class Daemon: @unchecked Sendable {
    private let o: DaemonOptions
    private let lock = NSRecursiveLock()
    private let started = Date()
    private var listeners: [Listener] = []
    /// Addresses that were not there at the start. Only their timer's queue uses it after that.
    private var missing: [String] = []
    /// The Wi-Fi listener, while it is on.
    private var radio: (host: String, listener: Listener)?
    private var timers: [DispatchSourceTimer] = []
    private var viewers: [ObjectIdentifier: Viewer] = [:]
    private var feeds: [String: Feed] = [:]
    private var opening: [String: Opening] = [:]
    private var actions: [String: Actions] = [:]
    /// The device most recently shown: where a new viewer starts, and what /v1/devices calls active.
    private var lastAvd: String?
    /// What each pinned Mac calls itself. Shown on screens, never written to a log.
    private var macNames: [String: String] = [:]
    private var heard: [String: Date] = [:]
    /// When each device was last used. One seen running for the first time counts from then.
    private var lastUsed: [String: Date] = [:]
    private var warnedAt: [String: Date] = [:]
    /// Devices with an install under way: in use however long it takes.
    private var busy: [String: Int] = [:]
    /// The newest build whose leftovers have been ended.
    private var restedAt = 0
    private var rested = false
    /// Devices that would not stop, so each is written down once.
    private var stuck: Set<String> = []
    private let additions = Additions()
    private var lastState: State?

    private var pausedText: String { "\(o.rig) is paused. Resume it on the rig." }
    public var ports: [Int] { lock.withLock { listeners }.map(\.port) }
    var wirelessPort: Int? { lock.withLock { radio?.listener.port } }

    public init(_ options: DaemonOptions) throws {
        o = options
        var binds: [String] = []
        for bind in o.bind where !binds.contains(bind) { binds.append(bind) }
        guard (1...maxListeners).contains(binds.count) else {
            throw BindError(why: "between 1 and \(maxListeners) bind addresses, got \(binds.count)")
        }
        guard !o.isLocal || binds.allSatisfy({ $0 == "127.0.0.1" }) else {
            throw BindError(why: "a local server listens on 127.0.0.1 only")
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
        for listener in lock.withLock({ listeners }) { listener.stop() }
        lock.withLock { radio }?.listener.stop()
        for feed in lock.withLock({ Array(feeds.values) }) { close(feed) }
    }

    /// The same check as at the start: an address that turns up on anything but Thunderbolt is not used.
    private func followCable() {
        for bind in missing where (try? checkBind(bind)) != nil {
            guard let listener = try? Listener(host: bind, port: o.port, trust: o.trust, serve: { [weak self] in self?.serve($0) }) else { continue }
            lock.withLock { listeners.append(listener) }
            missing.removeAll { $0 == bind }
        }
    }

    /// On, off, or on another address since the last look. Only this timer's queue calls it.
    func followWireless() {
        let host = !o.isLocal && o.wireless() ? o.wirelessAddress() : nil
        let now = lock.withLock { radio }
        guard host != now?.host || now?.listener.isBroken == true else { return }
        lock.withLock { radio = nil }
        now?.listener.stop()
        guard let host else { return }
        do {
            let listener = try Listener(host: host, port: o.port, trust: o.trust, isWireless: true) { [weak self] in self?.serve($0) }
            lock.withLock { radio = (host, listener) }
        } catch {
            // Tried again in 2 seconds. The address stays out of the log.
            FileHandle.standardError.write(Data("mobilerigd: could not listen on Wi-Fi\n".utf8))
        }
    }

    private func flush() {
        for feed in lock.withLock({ Array(feeds.values) }) { feed.flush() }
    }

    // MARK: Feeds

    /// Ends a feed; whoever still watches it is shown nothing.
    private func close(_ feed: Feed, ifUnwatched: Bool = false) {
        lock.lock()
        guard !ifUnwatched || feed.watchers.isEmpty, let watching = feed.end() else {
            lock.unlock()
            return
        }
        if feeds[feed.avd] === feed { feeds[feed.avd] = nil }
        if lastAvd == feed.avd { lastAvd = nil }
        for viewer in watching {
            viewer.feed = nil
            tell(viewer, device: nil)
        }
        lock.unlock()
        feed.session.close()
    }

    private func tell(_ viewer: Viewer, device: String?) {
        if o.devices != nil { viewer.sink.send(text: Outgoing.device(device)) }
    }

    /// The feed for a running device, waiting for it to open; or the reason there is none.
    private func feed(for avd: String) -> Result<Feed, OpenError> {
        if o.paused() { return .failure(OpenError(pausedText)) }
        lock.lock()
        if let have = feeds[avd] {
            lock.unlock()
            return .success(have)
        }
        let pending = startOpening(avd)
        pending?.held = true
        lock.unlock()
        guard let pending else { return .failure(OpenError(openingText)) }
        pending.done.wait()
        return pending.result
    }

    private var openingText: String { "\(o.rig) is still opening other devices." }

    /// With the lock held: the open under way, or a new one on a thread of its own. Nil when too many are.
    private func startOpening(_ avd: String) -> Opening? {
        if let pending = opening[avd] { return pending }
        guard opening.count < maxOpening else { return nil }
        let mine = Opening()
        mine.done.enter()
        opening[avd] = mine
        Thread.detachNewThread { [self] in
            let result = openFeed(avd)
            // Before anyone can see the feed, and outside the lock: it starts processes.
            if case .success(let feed) = result { feed.start() }
            deliver(mine, avd, result)
        }
        return mine
    }

    /// Shows what was opened to whoever still wants it, and closes it when nobody does.
    private func deliver(_ mine: Opening, _ avd: String, _ result: Result<Feed, OpenError>) {
        var left: [Feed] = []
        lock.lock()
        mine.result = result
        opening[avd] = nil
        let takers = mine.viewers.filter { !$0.gone && $0.wanted == avd }
        switch result {
        case .success(let feed):
            feeds[avd] = feed
            for viewer in takers { if let old = move(viewer, to: feed) { left.append(old) } }
            if !mine.held { left.append(feed) }
        case .failure(let why):
            for viewer in takers { refuse(viewer, why.words) }
        }
        lock.unlock()
        for feed in left { close(feed, ifUnwatched: true) }
        mine.done.leave()
    }

    private func openFeed(_ avd: String) -> Result<Feed, OpenError> {
        guard let manager = o.devices?.manager else { return .failure(OpenError("This rig has no device manager.")) }
        guard let device = manager.list().first(where: { $0.avd == avd }) else {
            return .failure(OpenError("No device named \(avd) on this rig."))
        }
        do {
            guard let session = try manager.open(avd) else { return .failure(OpenError("\(device.name) is not running.")) }
            return .success(Feed(avd: avd, session: session))
        } catch let error as OpenError {
            return .failure(error)
        } catch {
            return .failure(OpenError("\(device.name) could not be opened."))
        }
    }

    /// With the lock held.
    private func watch(_ viewer: Viewer, _ feed: Feed) {
        viewer.feed = feed
        lastAvd = feed.avd
        used(feed.avd)
        feed.attach(viewer)
    }

    /// With the lock held. Returns the feed it left, when nobody watches that one now.
    private func move(_ viewer: Viewer, to feed: Feed?) -> Feed? {
        guard viewer.feed !== feed else { return nil }
        var abandoned: Feed?
        if let old = viewer.feed {
            viewer.feed = nil
            if old.detach(viewer) == 0 { abandoned = old }
        }
        if let feed { watch(viewer, feed) }
        return abandoned
    }

    /// Takes a viewer off its feed. A device nobody watches is closed, freeing the rig.
    private func unwatch(_ viewer: Viewer) {
        if let abandoned = lock.withLock({ move(viewer, to: nil) }) { close(abandoned, ifUnwatched: true) }
    }

    /// With the lock held: says why, and what the viewer is still shown.
    private func refuse(_ viewer: Viewer, _ why: String) {
        viewer.sink.send(text: Outgoing.notice(error: true, why))
        tell(viewer, device: viewer.feed?.avd)
    }

    /// Shows a device (or none) to one viewer. It never waits, so a window can leave a slow one.
    private func select(_ viewer: Viewer, _ avd: String?) {
        let paused = o.paused()
        var abandoned: Feed?
        lock.lock()
        viewer.wanted = avd
        if viewer.gone {
        } else if let avd {
            if viewer.feed?.avd == avd {
                tell(viewer, device: avd)
            } else if paused {
                refuse(viewer, pausedText)
            } else if let feed = feeds[avd] {
                abandoned = move(viewer, to: feed)
            } else if let pending = startOpening(avd) {
                if !pending.viewers.contains(where: { $0 === viewer }) { pending.viewers.append(viewer) }
            } else {
                refuse(viewer, openingText)
            }
        } else {
            abandoned = move(viewer, to: nil)
            tell(viewer, device: nil)
        }
        lock.unlock()
        if let abandoned { close(abandoned, ifUnwatched: true) }
    }

    // MARK: The stream

    func join(_ sink: any FrameSink, by: String?, isWireless: Bool = false) -> Viewer {
        let viewer = Viewer(sink, by: by, pace: isWireless ? Pace() : nil)
        if isWireless { sink.send(text: Outgoing.pace) }
        var reopen: String?
        lock.withLock {
            viewers[ObjectIdentifier(viewer)] = viewer
            // A new viewer starts on what was shown last, and can pick another.
            if let lastAvd, let feed = feeds[lastAvd] {
                watch(viewer, feed)
            } else {
                tell(viewer, device: nil)
                reopen = lastAvd
            }
        }
        if let reopen { select(viewer, reopen) }
        return viewer
    }

    func leave(_ viewer: Viewer) {
        lock.withLock {
            viewer.gone = true
            viewers[ObjectIdentifier(viewer)] = nil
            for pending in opening.values { pending.viewers.removeAll { $0 === viewer } }
        }
        unwatch(viewer)
    }

    /// One message from a viewer. One bad message ends the session.
    func receive(_ data: Data, from viewer: Viewer, isText: Bool = true) {
        // Binary is video, rig to Mac.
        guard isText else { return viewer.sink.close(code: 1008, reason: "control messages are text") }
        let message: ControlMessage
        do {
            message = try ControlMessage.parse(data)
        } catch {
            return viewer.sink.close(code: 1008, reason: error.reason)
        }
        let feed = lock.withLock { viewer.feed }
        switch message {
        case .ping(let id): viewer.sink.send(text: Outgoing.pong(id))
        case .select(let avd): select(viewer, avd)
        case .refresh: feed?.refresh(viewer)
        case .seen: if let feed { feed.answered(viewer) } else { viewer.pace?.answered() }
        case .touch(let id, let x, let y, let down):
            used(feed?.avd)
            feed?.session.touch(id, x, y, down)
        case .key(let key):
            used(feed?.avd)
            feed?.session.key(key)
        case .rotate(let landscape):
            act(viewer, feed, "rotate", landscape ? "landscape" : "portrait") { $0.rotate(landscape: landscape) }
        case .posture(let posture):
            act(viewer, feed, "posture", posture.rawValue) { $0.posture(posture) }
        case .openUrl(let url):
            act(viewer, feed, "openUrl", url) { $0.openURL(url) }
        case .app(let name, let package):
            guard let action = AppAction(rawValue: name) else { return }
            act(viewer, feed, "app.\(name)", package) { $0.app(action, package) }
        case .rigOnly(let type):
            viewer.sink.close(code: 1008, reason: "\(type) is rig -> Mac only")
        }
    }

    private func act(
        _ viewer: Viewer, _ feed: Feed?, _ action: String, _ target: String,
        _ run: @escaping @Sendable (any DeviceActions) -> ActionResult
    ) {
        guard let feed else {
            let why = o.devices != nil ? "Open a running device first." : "This rig has no device manager."
            return viewer.sink.send(text: Outgoing.notice(error: true, why))
        }
        used(feed.avd)
        let line: Actions? = lock.withLock {
            let line = actions[feed.avd] ?? Actions()
            actions[feed.avd] = line
            guard line.count < maxActions else { return nil }
            line.count += 1
            return line
        }
        guard let line else {
            o.audit?.record(action, target, ok: false, by: viewer.by)
            return viewer.sink.send(text: Outgoing.notice(error: true, "\(feed.avd) is still working on earlier requests."))
        }
        line.queue.async { [self] in
            let result = run(feed.session.actions)
            lock.withLock { line.count -= 1 }
            o.audit?.record(action, target, ok: result.ok, by: viewer.by)
            viewer.sink.send(text: Outgoing.notice(error: !result.ok, result.text))
        }
    }

    // MARK: Idle and pause

    private func used(_ avd: String?) {
        guard let avd else { return }
        lock.withLock {
            lastUsed[avd] = o.now()
            warnedAt[avd] = nil
        }
    }

    private func inUse<T>(_ avd: String, _ work: () -> T) -> T {
        lock.withLock { busy[avd, default: 0] += 1 }
        defer {
            lock.withLock {
                let left = (busy[avd] ?? 1) - 1
                busy[avd] = left > 0 ? left : nil
            }
            used(avd)
        }
        return work()
    }

    /// Shuts down what has been left alone too long, to give the rig its memory back.
    func sweep() {
        let limit = Double(o.idleMinutes()) * 60
        // Switched off and on again, every device starts afresh.
        if limit <= 0 { return lock.withLock { lastUsed = [:] } }
        guard let manager = o.devices?.manager else { return }
        let builds = o.builds?.activity ?? (building: false, lastFinished: 0)
        // Gradle's daemons hold gigabytes long after the last build, however short it was.
        let finished = Date(timeIntervalSince1970: Double(builds.lastFinished) / 1000)
        if !builds.building, builds.lastFinished > restedAt, o.now().timeIntervalSince(finished) >= limit {
            o.builds?.rest()
            restedAt = builds.lastFinished
        }
        // A real phone is never shut down.
        let running = manager.list().filter { $0.state == .running && $0.kind != .usb }
        var overdue: [(Device, Feed?)] = []
        lock.lock()
        // One that stopped some other way starts afresh next time.
        lastUsed = lastUsed.filter { avd, _ in running.contains { $0.avd == avd } }
        for device in running {
            let avd = device.avd
            if builds.building || busy[avd] != nil || lastUsed[avd] == nil { used(avd) }
            let left = limit - o.now().timeIntervalSince(lastUsed[avd]!)
            if left > idleWarningSeconds {
                warnedAt[avd] = nil
            } else if let warned = warnedAt[avd] {
                // Counted from the warning too, so a time just made shorter still gives it in full.
                if left <= 0, o.now().timeIntervalSince(warned) >= idleWarningSeconds {
                    lastUsed[avd] = nil
                    overdue.append((device, feeds[avd]))
                }
            } else {
                warnedAt[avd] = o.now()
                feeds[avd]?.say(error: false, "\(device.name) shuts down in \(Int(idleWarningSeconds) / 60) min if nothing is done on it.")
            }
        }
        lock.unlock()
        for (device, watched) in overdue {
            if let watched {
                watched.say(error: false, "\(device.name) was shut down: nothing was done on it for \(Int(limit) / 60) min.")
                close(watched)
            }
            let result = manager.stop(device.avd)
            o.audit?.record("device.stop", "\(device.avd) (idle)", ok: result.ok)
        }
    }

    private struct State: Equatable, Encodable {
        var linked: [String]
        var building: Bool
    }

    private func noteState() {
        guard let file = o.stateFile else { return }
        let building = o.builds?.activity.building ?? false
        let state = lock.withLock {
            let watching = Set(viewers.values.compactMap(\.by))
            let linked = o.peerNames.filter { watching.contains($0) || o.now().timeIntervalSince(heard[$0] ?? .distantPast) < linkedSeconds }
            return State(linked: linked.sorted(), building: building)
        }
        guard state != lastState else { return }
        if writePrivate(json(state), to: file) {
            lastState = state
        } else {
            FileHandle.standardError.write(Data("mobilerigd: could not write its state\n".utf8))
        }
    }

    private func writePrivate(_ data: Data, to path: String) -> Bool {
        let fd = open(path, O_WRONLY | O_CREAT | O_TRUNC, 0o600)
        guard fd >= 0 else { return false }
        defer { Darwin.close(fd) }
        return data.withUnsafeBytes { write(fd, $0.baseAddress, $0.count) } == data.count
    }

    /// Paused at the rig: what runs is ended, and the Macs watching are told.
    func settle() {
        noteState()
        guard o.paused() else {
            rested = false
            stuck = []
            return
        }
        // Newest first, so a waiting build is gone before the running one makes way for it.
        for build in o.builds?.list().builds ?? [] where !build.isDone {
            _ = o.builds?.cancel(build.id)
        }
        if !rested && o.builds?.activity.building != true {
            o.builds?.rest()
            rested = true
        }
        for feed in lock.withLock({ Array(feeds.values) }) {
            feed.say(error: false, pausedText)
            close(feed)
        }
        additions.cancelAll()
        guard let manager = o.devices?.manager else { return }
        // A real phone is never shut down.
        for device in manager.list() where device.kind != .usb && device.state != .off && device.state != .stopping {
            let result = manager.stop(device.avd)
            if result.ok || !stuck.contains(device.avd) {
                o.audit?.record("device.stop", "\(device.avd) (paused)", ok: result.ok)
            }
            if !result.ok { stuck.insert(device.avd) }
        }
    }

    // MARK: Requests

    private func serve(_ connection: Connection) {
        // A pool for each request: a kept-alive connection's thread never ends to drain one.
        while autoreleasepool(invoking: { serveOne(connection) }) {}
    }

    /// False when the connection is done with.
    private func serveOne(_ connection: Connection) -> Bool {
        guard let request = Request.read(from: connection) else { return false }
        /// The peer's callsign, when it is one of the pinned ones. A label from a peer that already
        /// passed mutual TLS, not a second proof of who it is.
        let by = request.headers["x-mobilerig-from"].flatMap { o.peerNames.contains($0) ? $0 : nil }
        if request.path == ["v1", "stream"] {
            guard let socket = WebSocket.accept(request, on: connection) else {
                _ = Response(status: 426, type: "text/plain", body: Data("expected a WebSocket upgrade".utf8))
                    .send(on: connection, keep: false)
                return false
            }
            let viewer = join(socket, by: by, isWireless: connection.isWireless)
            socket.read(limit: Limits.controlMessageBytes) { data, isText in receive(data, from: viewer, isText: isText) }
            leave(viewer)
            return false
        }
        if request.headers["expect"]?.lowercased() == "100-continue" {
            connection.write(Data("HTTP/1.1 100 Continue\r\n\r\n".utf8))
        }
        var body = Body(connection: connection, left: request.length ?? 0)
        let response = respond(to: request, by: by, body: &body)
        // Unread bytes would be taken for the next request, and a client still sending may never
        // see the answer.
        let keep = body.drain() && request.headers["connection"]?.lowercased() != "close"
        return response.send(on: connection, keep: keep)
    }

    /// What is left of a request's body.
    struct Body {
        let connection: Connection
        var left: Int

        mutating func next() -> Data? {
            guard left > 0, let piece = connection.readSome(min(left, 256 * 1024), timeout: 30) else { return nil }
            left -= piece.count
            return piece
        }

        mutating func all(limit: Int) -> Data? {
            guard left <= limit else { return nil }
            var out = Data()
            while left > 0 {
                guard let piece = next() else { return nil }
                out.append(piece)
            }
            return out
        }

        /// False when the connection can't carry another request.
        mutating func drain() -> Bool {
            guard left <= Limits.installBytes else { return false }
            while left > 0 {
                if next() == nil { return false }
            }
            return true
        }
    }

    private func noteName(_ request: Request, _ by: String?) {
        guard let by, let said = request.headers["x-mobilerig-computer"]?.removingPercentEncoding else { return }
        let name = String(
            String(String.UnicodeScalarView(said.unicodeScalars.filter {
                ![.control, .format, .surrogate, .privateUse, .unassigned].contains($0.properties.generalCategory)
            })).trimmingCharacters(in: .whitespaces).prefix(64))
        lock.withLock {
            guard !name.isEmpty, macNames[by] != name else { return }
            macNames[by] = name
            if let file = o.namesFile, !writePrivate(json(macNames), to: file) {
                FileHandle.standardError.write(Data("mobilerigd: could not keep the Macs' names\n".utf8))
            }
        }
    }

    private func hear(_ by: String?) {
        if let by { lock.withLock { heard[by] = o.now() } }
    }

    private func reply(_ result: ActionResult, confirm: Bool = false, status: Int? = nil) -> Response {
        .json(
            ActionReply(ok: result.ok, text: result.text.cut(to: 500), confirm: confirm ? true : nil),
            status: status ?? (result.ok ? 200 : 409))
    }

    private var noBuilds: Response { .failure("This rig does not build.", status: 404) }

    /// A refusal because the rig is paused, written down like any other.
    private func refusePaused(_ by: String?, _ action: String, _ target: String) -> Response {
        o.audit?.record(action, "\(target) (refused: paused)", ok: false, by: by)
        return reply(.fail(pausedText))
    }

    private func respond(to request: Request, by: String?, body: inout Body) -> Response {
        let path = request.path
        guard path.first == "v1", path.count >= 2 else { return .notFound }
        switch (request.method, path[1], path.count) {
        case ("GET", "hello", 2):
            return .json(Hello(version: o.version, rig: o.rig, wireless: lock.withLock { radio } != nil ? o.wirelessName() : nil))
        case ("GET", "rig", 2):
            noteName(request, by)
            hear(by)
            return .json(rigStatus())
        case ("GET", "activity", 2):
            hear(by)
            return .json(activity())
        case ("GET", "devices", 2):
            hear(by)
            return .json(deviceList())
        case ("GET", "catalog", 2):
            guard let manager = o.devices?.manager else { return noDevices }
            return .json(manager.catalog())
        case ("POST", "devices", 2):
            return addDevice(request, by, &body)
        case ("POST", "adding", 4) where path[3] == "cancel":
            return additions.remove(buildID(path[2])) ? reply(.done("Canceled.")) : .failure("Nothing like that is being added.", status: 404)
        case ("GET", "devices", 4) where path[3] == "belongings":
            return belongings(path[2], by)
        case ("POST", "devices", 4) where path[3] == "delete":
            return deleteDevice(path[2], request, by, &body)
        case ("POST", "devices", 4):
            return deviceAction(path[2], path[3], request, by, &body)
        case ("GET", "builds", 2):
            return o.builds.map { .json($0.list()) } ?? noBuilds
        case ("POST", "builds", 2):
            guard let builds = o.builds else { return noBuilds }
            return smallRequest(request, &body, "bad build request", BuildRequest.init(request:)) { asked in
                if o.paused() { return refusePaused(by, "build.start", asked.project) }
                let r = builds.start(asked.project, for: asked.platform, by: by)
                return .json(r, status: r.ok ? 200 : 409)
            }
        case ("POST", "builds", 3) where path[2] == "clear":
            return projectRequest(request, &body) { project, builds in
                let r = builds.clear(project, by: by)
                return .json(ActionReply(ok: r.ok, text: r.text), status: r.ok ? 200 : 409)
            }
        case ("GET", "builds", 4) where path[3] == "log":
            let from = request.query["from"].flatMap { Int($0) } ?? 0
            guard let log = o.builds?.log(buildID(path[2]), from: from) else { return .failure("No such build.", status: 404) }
            return .json(log)
        case ("POST", "builds", 4) where path[3] == "cancel":
            guard let builds = o.builds else { return noBuilds }
            var r = builds.cancel(buildID(path[2]), by: by)
            if !r.ok { r.id = nil }
            return .json(r, status: r.ok ? 200 : 409)
        case ("POST", "builds", 5) where path[3] == "install":
            return installBuild(buildID(path[2]), on: path[4], by)
        case ("GET", "builds", 4) where path[3] == "artifact":
            return sendBuild(buildID(path[2]), by)
        default:
            return .notFound
        }
    }

    private func buildID(_ text: String) -> Int { matches(text, #/[1-9][0-9]{0,8}/#) ? Int(text)! : 0 }

    /// The body of a build request and of a clear: a project's name and nothing else.
    private func projectRequest(_ request: Request, _ body: inout Body, _ then: (String, BuildQueue) -> Response) -> Response {
        guard let builds = o.builds else { return noBuilds }
        return smallRequest(request, &body, "bad build request", projectName) { then($0, builds) }
    }

    /// A small JSON body of a stated size, read whole and checked by `parse` before anything acts on it.
    private func smallRequest<T>(
        _ request: Request, _ body: inout Body, _ refusal: String, _ parse: (Data) -> T?, _ then: (T) -> Response
    ) -> Response {
        guard let length = request.length else { return .failure("Content-Length is required.", status: 411) }
        guard length <= Limits.requestBodyBytes else { return .failure("Request too large.", status: 413) }
        guard let data = body.all(limit: Limits.requestBodyBytes), let parsed = parse(data) else { return .failure(refusal, status: 400) }
        return then(parsed)
    }

    // MARK: Adding and deleting devices

    private var noDevices: Response { .failure("This rig has no device manager.", status: 404) }

    private func addDevice(_ request: Request, _ by: String?, _ body: inout Body) -> Response {
        guard let manager = o.devices?.manager else { return noDevices }
        return smallRequest(request, &body, "bad device request", NewDevice.init(request:)) { new in
            let target = new.auditTarget
            if o.paused() { return refusePaused(by, "device.create", target) }
            let audit = o.audit
            let isTaken = additions.add(new) { making in
                manager.create(new, making)
            } ended: { result in
                audit?.record("device.create", target, ok: result.ok, by: by)
            }
            guard isTaken else {
                audit?.record("device.create", "\(target) (refused: too many)", ok: false, by: by)
                return reply(.fail("\(o.rig) is still adding other devices."))
            }
            return reply(.done("Adding \(new.name)."))
        }
    }

    private func belongings(_ avd: String, _ by: String?) -> Response {
        guard let manager = o.devices?.manager else { return noDevices }
        guard Name.isDevice(avd) else { return .failure("bad device name", status: 400) }
        guard var found = manager.belongings(avd) else { return .failure("No device named \(avd) that can be deleted.", status: 404) }
        found.openOn = lock.withLock {
            Set(viewers.values.filter { $0.feed?.avd == avd && $0.by != by }.compactMap(\.by)).sorted().map { macNames[$0] ?? $0 }
        }
        return .json(found)
    }

    private func deleteDevice(_ avd: String, _ request: Request, _ by: String?, _ body: inout Body) -> Response {
        guard let manager = o.devices?.manager else { return noDevices }
        guard Name.isDevice(avd) else { return .failure("bad device name", status: 400) }
        return smallRequest(request, &body, "bad delete request", deleteKey) { key in
            if o.paused() { return refusePaused(by, "device.delete", avd) }
            // Asked first: a refused delete must not close the windows of whoever uses the device.
            guard manager.belongings(avd)?.key == key else {
                o.audit?.record("device.delete", "\(avd) (refused: changed)", ok: false, by: by)
                return reply(.fail("That device has changed or is gone. Look at it again before you delete it."))
            }
            if let watched = lock.withLock({ feeds[avd] }) { close(watched) }
            let result = manager.delete(avd, key: key)
            if result.ok { lock.withLock { (lastUsed[avd], warnedAt[avd], actions[avd]) = (nil, nil, nil) } }
            o.audit?.record("device.delete", avd, ok: result.ok, by: by)
            return reply(result)
        }
    }

    private func deviceList() -> DeviceList {
        let devices = o.devices?.manager.list() ?? []
        // A device that stopped under us is no longer shown.
        for feed in lock.withLock({ Array(feeds.values) }) where !devices.contains(where: { $0.avd == feed.avd && $0.state == .running }) {
            close(feed)
        }
        let adding = additions.list
        return DeviceList(devices: devices, adding: adding.isEmpty ? nil : adding, active: lock.withLock { lastAvd })
    }

    /// The rig's memory and how many devices it holds; `avd` sizes the next one, `whole` with all of iOS.
    private func capacityNow(for avd: String? = nil, whole: Bool = false) -> (memory: HostMemory?, capacity: Capacity)? {
        guard let manager = o.devices?.manager else { return nil }
        let memory = o.hostMemory()
        let all = manager.memory()
        let running = all.filter(\.running).map { $0.usedBytes ?? expectedBytes($0) }
        let next =
            avd.map { id in expectedBytes(all.first { $0.avd == id }, whole: whole) }
            ?? (running.isEmpty ? expectedBytes(all.first) : running.reduce(0, +) / running.count)
        return (
            memory,
            capacity(
                totalBytes: memory?.totalBytes ?? totalMemoryBytes, runningBytes: running, nextBytes: next,
                pressure: memory?.pressure ?? .normal))
    }

    private func activity() -> Activity {
        let group = DispatchGroup()
        var hardware: Hardware?
        var rows: [Workload] = []
        // Threads, not the shared pool: a hung simctl would fill it.
        func aside(_ work: @escaping () -> Void) {
            group.enter()
            Thread.detachNewThread {
                work()
                group.leave()
            }
        }
        aside { [o] in hardware = o.sampler?.latest() }
        aside { [o] in rows = o.devices?.manager.workloads() ?? [] }
        let now = capacityNow()
        group.wait()

        var workloads = rows.map { row in
            var row = row
            row.stream = lock.withLock { feeds[row.id] }?.streamFigures
            return row
        }
        // Everything that is not a device: macOS, mobilerigd, adb. One row, so no process is named.
        let devicesMemory = rows.reduce(0) { $0 + $1.memBytes }
        let cpuTotal = hardware.map { $0.p.pct * Double($0.p.cores) + $0.e.pct * Double($0.e.cores) }
        let devicesCPU = rows.reduce(0) { $0 + ($1.cpuPct ?? 0) }
        workloads.append(
            Workload(
                id: "system", name: "everything else", kind: .system, state: .running,
                memBytes: now?.memory.map { max(0, $0.usedBytes - devicesMemory) } ?? 0,
                cpuPct: cpuTotal.map { Int(max(0, $0 - Double(devicesCPU)).rounded()) },
                gpuPct: hardware.map { Int($0.gpu.pct.rounded()) }))
        return Activity(
            rig: o.rig, hardware: hardware, memory: now?.memory, capacity: now?.capacity,
            workloads: Array(workloads.prefix(32)), paused: o.paused() ? true : nil)
    }

    private func rigStatus() -> RigStatus {
        let names = lock.withLock { macNames }
        let peers = o.trust.peers.enumerated().map { i, certificate in
            let given = i < o.peerNames.count ? o.peerNames[i] : ""
            let name = Name.isCallsign(given) ? given : "peer-\(i + 1)"
            return RigStatus.Peer(name: name, key: Keys.fingerprint(pem: certificate), computer: names[name])
        }
        let memory = o.hostMemory()
        return RigStatus(
            rig: o.rig, version: o.version, key: Keys.fingerprint(pem: o.trust.certificate),
            computer: o.computer.flatMap { $0.isEmpty ? nil : String($0.prefix(64)) },
            uptimeS: Int(Date().timeIntervalSince(started)), source: o.source.cut(to: 32), cpu: cpuBusy(),
            memUsedBytes: memory?.usedBytes ?? 0, memTotalBytes: totalMemoryBytes, memory: memory,
            emulators: o.devices.map { Array($0.manager.memory().prefix(64)) },
            peers: Array(peers.prefix(32)), activity: o.audit?.recent(20) ?? [])
    }

    private func deviceAction(_ avd: String, _ action: String, _ request: Request, _ by: String?, _ body: inout Body) -> Response {
        guard let manager = o.devices?.manager else { return .failure("This rig has no device manager.", status: 404) }
        guard Name.isDevice(avd) else { return .failure("bad device name", status: 400) }
        guard let device = manager.list().first(where: { $0.avd == avd }) else {
            return .failure("No device named \(avd) on this rig.", status: 404)
        }
        if o.paused() && (action == "boot" || action == "install") {
            return refusePaused(by, action == "boot" ? "device.boot" : "install", avd)
        }
        switch action {
        case "boot":
            // Memory is the limit that hangs a rig, so the guard lives here, not in the app.
            let whole = device.kind == .simulator && request.query["whole"] == "1"
            let target = whole ? "\(avd) (all of iOS)" : avd
            let cap = device.kind == .usb ? nil : capacityNow(for: avd, whole: whole)?.capacity
            if let cap, bootGuard(cap) == .refuse {
                o.audit?.record("device.boot", "\(target) (refused: full)", ok: false, by: by)
                let instead = whole ? "boot it without all of iOS" : "pick a smaller one"
                return reply(.fail("\(o.rig) is full: \(cap.running) of \(cap.max). Stop a device first, or \(instead)."))
            }
            if let cap, bootGuard(cap) == .warn, request.query["confirm"] != "1" {
                return reply(
                    .fail(
                        "\(cap.running) running, \(cap.comfortable) is comfortable and \(cap.max) is the most. Booting \(device.name) leaves less than a build needs. Boot anyway?"
                    ), confirm: true)
            }
            used(avd)
            let result = manager.boot(avd, whole: whole)
            o.audit?.record("device.boot", target, ok: result.ok, by: by)
            return reply(result)
        case "stop":
            if let watched = lock.withLock({ feeds[avd] }) { close(watched) }
            let result = manager.stop(avd)
            o.audit?.record("device.stop", avd, ok: result.ok, by: by)
            return reply(result)
        case "select":
            // The older way: show it on every connected viewer. A viewer now picks its own over the stream.
            if o.paused() { return reply(.fail(pausedText)) }
            guard device.state == .running else { return reply(.fail("\(device.name) is not running.")) }
            var chosen: Feed?
            if !lock.withLock({ viewers.isEmpty }) {
                switch feed(for: avd) {
                case .success(let found): chosen = found
                case .failure(let why): return reply(.fail(why.words))
                }
            }
            let left: [Feed] = lock.withLock {
                lastAvd = avd
                guard let chosen, feeds[avd] === chosen else { return [] }
                return viewers.values.compactMap { move($0, to: chosen) }
            }
            for feed in left { close(feed, ifUnwatched: true) }
            return reply(.done("Showing \(device.name)."))
        case "install":
            return inUse(avd) { install(device, request, by, &body) }
        default:
            return .failure("unknown action", status: 404)
        }
    }

    private func install(_ device: Device, _ request: Request, _ by: String?, _ body: inout Body) -> Response {
        guard let devices = o.devices else { return .failure("no device manager", status: 404) }
        // An iOS build is a folder, so it travels zipped; an APK is already a zip.
        let ios = device.platform == .ios
        guard let declared = request.length, declared > 0 else { return .failure("Content-Length is required.", status: 411) }
        guard declared <= Limits.installBytes else { return .failure("Build too large.", status: 413) }
        guard device.state == .running else { return reply(.fail("\(device.name) is not running.")) }

        try? FileManager.default.createDirectory(atPath: devices.uploads, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        let name = (0..<12).map { _ in String(format: "%02x", UInt8.random(in: 0...255)) }.joined()
        let path = "\(devices.uploads)/\(name).\(ios ? "zip" : "apk")"
        func audit(_ ok: Bool) {
            o.audit?.record("install", "\(device.avd) (\(String(format: "%.1f", Double(declared) / 1024 / 1024)) MB)", ok: ok, by: by)
        }
        // Streamed to a private file as it comes: never held whole in memory.
        let fd = open(path, O_WRONLY | O_CREAT | O_EXCL, 0o600)
        guard fd >= 0 else { return .failure("The rig could not take the upload.", status: 500) }
        defer {
            Darwin.close(fd)
            unlink(path)
        }
        var head = Data()
        while let piece = body.next() {
            if head.count < 4 { head.append(piece.prefix(4 - head.count)) }
            guard piece.withUnsafeBytes({ write(fd, $0.baseAddress, $0.count) }) == piece.count else {
                audit(false)
                return .failure("The rig could not take the upload.", status: 500)
            }
        }
        guard body.left == 0 else {
            audit(false)
            return .failure("The upload was cut short.", status: 400)
        }
        guard looksLikeZip(head) else {
            audit(false)
            return .failure(ios ? "That file is not a zipped .app." : "That file is not an APK.", status: 415)
        }
        let result = devices.manager.install(device.avd, path: path)
        audit(result.ok)
        return reply(result.ok ? .done("Installed on \(device.name).") : result)
    }

    private func installBuild(_ id: Int, on avd: String, _ by: String?) -> Response {
        guard let builds = o.builds, let manager = o.devices?.manager else { return noBuilds }
        guard Name.isDevice(avd) else { return .failure("bad device name", status: 400) }
        guard let found = builds.artifact(id) else { return reply(.fail("Build #\(id) has no app."), status: 404) }
        if o.paused() { return refusePaused(by, "build.install", "#\(id) on \(avd)") }
        guard let device = manager.list().first(where: { $0.avd == avd }) else {
            return reply(.fail("No device named \(avd) on this rig."), status: 404)
        }
        let platform = found.build.platform ?? .android
        guard device.platform == platform else {
            return reply(.fail("\(device.name) is not an \(platform == .ios ? "iOS simulator" : "Android device")."))
        }
        guard device.state == .running else { return reply(.fail("\(device.name) is not running.")) }
        let result = inUse(avd) { manager.install(avd, path: found.path) }
        o.audit?.record("build.install", "\(found.build.project) #\(found.build.id) on \(avd)", ok: result.ok, by: by)
        guard result.ok else { return reply(result) }
        let opened = found.build.artifact?.appId.map { launch(avd, $0) } ?? false
        return reply(
            .done(opened ? "Installed and opened on \(device.name)." : "Installed on \(device.name). Open the app on the device."))
    }

    /// Opens an installed app, through the watched session when there is one.
    private func launch(_ avd: String, _ appId: String) -> Bool {
        if let watched = lock.withLock({ feeds[avd] }) { return watched.session.actions.app(.launch, appId).ok }
        guard let session = try? o.devices?.manager.open(avd) else { return false }
        defer { session.close() }
        return session.actions.app(.launch, appId).ok
    }

    /// A passed build's APK, for a Mac to put on a phone of its own.
    private func sendBuild(_ id: Int, _ by: String?) -> Response {
        guard let builds = o.builds else { return noBuilds }
        guard let found = builds.artifact(id), found.build.platform != .ios else { return reply(.fail("Build #\(id) has no APK."), status: 404) }
        o.audit?.record("build.download", "\(found.build.project) #\(found.build.id)", ok: true, by: by)
        return Response(status: 200, type: "application/vnd.android.package-archive", file: found.path)
    }
}
