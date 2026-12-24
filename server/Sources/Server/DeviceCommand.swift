// `mobilerigd devices …`: what the rig's own window runs, as _mobilerig, to list, add and delete devices. That window holds
// no key to ask the server with. The same adapters do the work, and it is audited and refused while paused, as over the wire.
import Foundation

public struct DeviceCommand: Sendable {
    let manager: any DeviceManager
    let audit: AuditLog
    let isPaused: @Sendable () -> Bool

    public init(manager: any DeviceManager, audit: AuditLog, isPaused: @escaping @Sendable () -> Bool) {
        (self.manager, self.audit, self.isPaused) = (manager, audit, isPaused)
    }

    private struct Row: Encodable {
        let device: Device
        let belongings: Belongings
    }

    private struct Progress: Encodable {
        let doneBytes: Int
        let totalBytes: Int
    }

    /// One JSON value a line; the last is the answer. 0 is done, 1 refused or failed, 2 a command that makes no sense.
    public func run(_ words: [String], _ making: Making? = nil, say: @escaping @Sendable (Data) -> Void) -> Int32 {
        func end(_ result: ActionResult) -> Int32 {
            say(json(ActionReply(ok: result.ok, text: result.text.cut(to: 500))))
            return result.ok ? 0 : 1
        }
        switch (words.first, words.count) {
        case ("list", 1):
            // A phone on a cable has nothing to delete, so it is not in it.
            let rows = manager.list().compactMap { d in manager.belongings(d.avd).map { Row(device: d, belongings: $0) } }
            say(json(rows))
            return 0
        case ("catalog", 1):
            say(json(manager.catalog()))
            return 0
        case ("add", 4):
            guard let new = NewDevice(model: words[1], system: words[2], name: words[3]) else { return 2 }
            if isPaused() {
                audit.record("device.create", "\(new.auditTarget) (refused: paused)", ok: false)
                return end(.fail(Self.paused))
            }
            let making = making ?? Making(), isPaused = isPaused
            // Pausing ends what the server is adding; this runs beside it, so it looks for itself.
            let watch = DispatchSource.makeTimerSource(queue: DispatchQueue(label: "mobilerig.pause"))
            watch.setEventHandler { if isPaused() { making.cancel() } }
            watch.schedule(deadline: .now(), repeating: 0.5)
            watch.resume()
            defer { watch.cancel() }
            let result = manager.create(new, making)
            audit.record("device.create", new.auditTarget, ok: result.ok)
            return end(result)
        case ("delete", 3):
            guard Name.isDevice(words[1]) else { return 2 }
            if isPaused() {
                audit.record("device.delete", "\(words[1]) (refused: paused)", ok: false)
                return end(.fail(Self.paused))
            }
            let result = manager.delete(words[1], key: words[2])
            audit.record("device.delete", words[1], ok: result.ok)
            return end(result)
        default:
            return 2
        }
    }

    private static let paused = "This rig is paused. Resume it first."

    /// Says how far a download is.
    public static func making(say: @escaping @Sendable (Data) -> Void) -> Making {
        Making { done, total in
            if let done, let total { say(json(Progress(doneBytes: done, totalBytes: total))) }
        }
    }
}
