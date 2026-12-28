// Who watches and what they watch: one feed per device, shared by its viewers.

import Darwin
import Foundation

/// Past this much unsent data a viewer is lagging: drop, never queue (latency is a feature).
let maxUnsentBytes = 512 * 1024
/// The last lines a Mac gets when it asks for a log.
let logHistory = 500
/// The stream figures on the Activity page cover this long.
private let windowSeconds = 2.0

final class Viewer: @unchecked Sendable {
    let sink: any FrameSink
    /// Which pinned Mac opened it, when it said.
    let by: String?
    /// True until it gets a key frame: inter frames are useless without one. Guarded by its feed.
    var needKey = true
    /// Guarded by the daemon and its feed together: read with either, set with both.
    var wantsLogs: Bool
    /// The device it watches. Guarded by the daemon, like the two below.
    var feed: Feed?
    var gone = false
    /// The device asked for last, so a slow open does not undo a later choice.
    var wanted: String?

    /// Only over Wi-Fi.
    let pace: Pace?

    init(_ sink: any FrameSink, by: String?, pace: Pace? = nil, wantsLogs: Bool = true) {
        (self.sink, self.by, self.pace, self.wantsLogs) = (sink, by, pace, wantsLogs)
    }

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
    /// Counts the times the log was read, so a late line of an ended reader is not taken for a new one's.
    private var logTurn = 0
    /// Starts and ends the log's reader, which starts processes: never with the lock held.
    private let logQueue = DispatchQueue(label: "mobilerig.log")
    /// On `logQueue` only: ends the reader that runs.
    private var endLog: (@Sendable () -> Void)?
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
            { [weak self] why in self?.failed(why) })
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

    // MARK: The log

    /// Read only while someone wants it: reading a simulator's costs more than showing its screen.
    func want(logs: Bool, _ viewer: Viewer) {
        lock.withLock {
            guard viewer.wantsLogs != logs else { return }
            viewer.wantsLogs = logs
            if logs { sendHistory(to: viewer) }
            settleLog()
        }
    }

    /// With the lock held. A reader that has just started has nothing yet, and sends its last lines itself.
    private func sendHistory(to viewer: Viewer) {
        // Those still waiting are in the history too: the others get them now, or this one would get them twice.
        sendPending(besides: viewer)
        for text in logBatches(history) { viewer.sink.send(text: text) }
    }

    /// Strong on purpose: a closed feed must still end its reader.
    private func settleLog() {
        logQueue.async { [self] in
            let isWanted = lock.withLock { open && viewers.contains(where: \.wantsLogs) }
            guard isWanted != (endLog != nil) else { return }
            endLog?()
            endLog = nil
            let turn = lock.withLock {
                logTurn += 1
                (history, pending) = ([], [])
                return logTurn
            }
            if isWanted { endLog = session.log { [weak self] line in self?.add(line, turn) } ?? {} }
        }
    }

    /// For a feed that has ended: returns once its reader has too, so none outlives mobilerigd.
    func finishLog() { logQueue.sync {} }

    private func add(_ line: LogLine, _ turn: Int) {
        lock.withLock {
            guard open, turn == logTurn else { return }
            history.append(line)
            if history.count > logHistory { history.removeFirst(history.count - logHistory) }
            pending.append(line)
        }
    }

    /// Log lines go out in batches, a few times a second.
    func flush() { lock.withLock { sendPending() } }

    /// With the lock held.
    private func sendPending(besides late: Viewer? = nil) {
        guard !pending.isEmpty else { return }
        let texts = logBatches(pending)
        pending = []
        for viewer in viewers where viewer.wantsLogs && viewer !== late { for text in texts { viewer.sink.send(text: text) } }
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
            if viewer.wantsLogs { sendHistory(to: viewer) }
            settleLog()
        }
    }

    /// Returns how many are left.
    func detach(_ viewer: Viewer) -> Int {
        lock.withLock {
            viewers.removeAll { $0 === viewer }
            steer()
            settleLog()
            return viewers.count
        }
    }

    /// Ends the feed and hands back who was watching; nil when it was closed already.
    func end() -> [Viewer]? {
        lock.withLock {
            guard open else { return nil }
            open = false
            settleLog()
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
final class Opening: @unchecked Sendable {
    let done = DispatchGroup()
    var result: Result<Feed, OpenError> = .failure(OpenError(""))
    /// Viewers to show it to once it is open.
    var viewers: [Viewer] = []
    /// A request is waiting for it too, so it stays open without a viewer.
    var held = false
}
