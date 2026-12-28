// Opening, showing and closing feeds.

import Darwin
import Foundation

/// Devices that may be opening at once; each has a thread.
private let maxOpening = 8

extension Daemon {
    // MARK: Feeds

    /// Ends a feed; whoever still watches it is shown nothing.
    func close(_ feed: Feed, ifUnwatched: Bool = false) {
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
        feed.finishLog()
    }

    func tell(_ viewer: Viewer, device: String?) {
        if o.devices != nil { viewer.sink.send(text: Outgoing.device(device)) }
    }

    /// The feed for a running device, waiting for it to open; or the reason there is none.
    func feed(for avd: String) -> Result<Feed, OpenError> {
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
    func watch(_ viewer: Viewer, _ feed: Feed) {
        viewer.feed = feed
        lastAvd = feed.avd
        used(feed.avd)
        feed.attach(viewer)
    }

    /// With the lock held. Returns the feed it left, when nobody watches that one now.
    func move(_ viewer: Viewer, to feed: Feed?) -> Feed? {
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
    func unwatch(_ viewer: Viewer) {
        if let abandoned = lock.withLock({ move(viewer, to: nil) }) { close(abandoned, ifUnwatched: true) }
    }

    /// With the lock held: says why, and what the viewer is still shown.
    private func refuse(_ viewer: Viewer, _ why: String) {
        viewer.sink.send(text: Outgoing.notice(error: true, why))
        tell(viewer, device: viewer.feed?.avd)
    }

    /// Shows a device (or none) to one viewer. It never waits, so a window can leave a slow one.
    func select(_ viewer: Viewer, _ avd: String?) {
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
}
