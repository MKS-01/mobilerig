// What mobilerigd remembers about each device between runs.
import Foundation

/// One value for each device, kept in a file, so a restarted mobilerigd still knows.
final class Kept<Value: Codable & Equatable & Sendable>: @unchecked Sendable {
    private let path: String?
    private let lock = NSLock()
    private var values: [String: Value]

    init(path: String?) {
        self.path = path
        let saved = path.flatMap { FileManager.default.contents(atPath: $0) }
        values = saved.flatMap { try? JSONDecoder().decode([String: Value].self, from: $0) } ?? [:]
    }

    subscript(id: String) -> Value? { lock.withLock { values[id] } }

    /// The file is written only when the value is another one.
    func change(_ id: String, _ edit: (Value?) -> Value) {
        lock.withLock {
            let next = edit(values[id])
            guard next != values[id] else { return }
            values[id] = next
            save()
        }
    }

    /// Its device is gone, and another may get its name.
    func forget(_ id: String) {
        lock.withLock { if values.removeValue(forKey: id) != nil { save() } }
    }

    /// With the lock held.
    private func save() {
        guard let path else { return }
        try? json(values).write(to: URL(filePath: path), options: .atomic)
    }
}

/// A young device is still growing, so its reading would let one boot too many through.
let settleSeconds = 60

/// How long one reading of the devices serves everyone who asks: each starts tools, and a Mac that shows them asks every
/// 2 s. What mobilerigd does itself shows at once all the same; this is how late a change made elsewhere may be.
let readingSeconds = 3.5

/// A reading as it is remembered: to the nearest 256 MiB, so the file is written when it matters and not every time.
/// Nil under 2 GiB, a device on its way up or down: noted, it would let one boot too many through.
func memorable(_ bytes: Int) -> Int? {
    let step = 256 * 1024 * 1024
    let rounded = (bytes + step / 2) / step * step
    return rounded >= 2 * 1024 * 1024 * 1024 ? rounded : nil
}
