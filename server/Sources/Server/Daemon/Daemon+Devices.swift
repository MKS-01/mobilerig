// Adding, deleting and acting on devices.

import Darwin
import Foundation

extension Daemon {
    // MARK: Adding and deleting devices

    var noDevices: Response { .failure("This rig has no device manager.", status: 404) }

    func addDevice(_ request: Request, _ by: String?, _ body: inout Body) -> Response {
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

    func belongings(_ avd: String, _ by: String?) -> Response {
        guard let manager = o.devices?.manager else { return noDevices }
        guard Name.isDevice(avd) else { return .failure("bad device name", status: 400) }
        guard var found = manager.belongings(avd) else { return .failure("No device named \(avd) that can be deleted.", status: 404) }
        found.openOn = lock.withLock {
            Set(viewers.values.filter { $0.feed?.avd == avd && $0.by != by }.compactMap(\.by)).sorted().map { macNames[$0] ?? $0 }
        }
        return .json(found)
    }

    func deleteDevice(_ avd: String, _ request: Request, _ by: String?, _ body: inout Body) -> Response {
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

    func deviceAction(_ avd: String, _ action: String, _ request: Request, _ by: String?, _ body: inout Body) -> Response {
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
}
