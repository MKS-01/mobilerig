// A viewer's stream and the messages it sends.

import Darwin
import Foundation

/// Actions one device may have running or waiting.
private let maxActions = 8

/// One device's actions, one at a time. Kept by id: reopening must not start another beside a hung one.
final class Actions: @unchecked Sendable {
    let queue = DispatchQueue(label: "mobilerig.actions", qos: .userInitiated)
    /// Running or waiting. Guarded by the daemon.
    var count = 0
}

extension Daemon {
    // MARK: The stream

    /// `asksForLogs`: it knows the `logs` message. An older app doesn't, and gets every device's log.
    func join(_ sink: any FrameSink, by: String?, isWireless: Bool = false, asksForLogs: Bool = false) -> Viewer {
        let viewer = Viewer(sink, by: by, pace: isWireless ? Pace() : nil, wantsLogs: !asksForLogs)
        if isWireless { sink.send(text: Outgoing.pace) }
        if asksForLogs { sink.send(text: Outgoing.logsOff) }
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
        case .logs(let on):
            // With the lock, or a device opening meanwhile could miss it.
            lock.withLock { if let feed = viewer.feed { feed.want(logs: on, viewer) } else { viewer.wantsLogs = on } }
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
}
