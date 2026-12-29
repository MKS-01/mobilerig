// The idle timer, the rig's pause and the state its own screen reads.

import Darwin
import Foundation

/// A Mac that asked this lately is connected: it asks every 15 s at the slowest.
private let linkedSeconds = 20.0
/// How long before a shutdown the Macs watching are told.
let idleWarningSeconds = 120.0

extension Daemon {
    // MARK: Idle and pause

    func used(_ avd: String?) {
        guard let avd else { return }
        lock.withLock {
            lastUsed[avd] = o.now()
            warnedAt[avd] = nil
        }
    }

    func inUse<T>(_ avd: String, _ work: () -> T) -> T {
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
        o.builds?.clearUnusedConfig()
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

    struct State: Equatable, Encodable {
        var linked: [String]
        var building: Bool
    }

    func noteState() {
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

    func writePrivate(_ data: Data, to path: String) -> Bool {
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
        tunnels.closeAll(pausedText)
        o.builds?.git?.closeAll(pausedText)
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
}
