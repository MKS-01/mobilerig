import Synchronization

/// What runs for a phone and must not outlive the app: its `adb` processes and the port forward.
/// Each ends once, when its session does or when the app quits.
public enum PhoneCleanup {
    private struct Entry {
        let end: @Sendable () async -> Void
        var running: Task<Void, Never>?
    }

    private static let entries = Mutex<(next: Int, open: [Int: Entry])>((0, [:]))

    public static var isNeeded: Bool { entries.withLock { !$0.open.isEmpty } }

    /// Returns what runs `end`, and waits for it.
    static func add(_ end: @escaping @Sendable () async -> Void) -> @Sendable () async -> Void {
        let id = entries.withLock { entries in
            entries.next += 1
            entries.open[entries.next] = Entry(end: end)
            return entries.next
        }
        return { await run(id) }
    }

    public static func runAll() async {
        // All at once: one that is slow must not keep the others from ending.
        await withDiscardingTaskGroup { group in
            for id in entries.withLock({ Array($0.open.keys) }) { group.addTask { await run(id) } }
        }
    }

    private static func run(_ id: Int) async {
        // Kept until it is over, so that quitting waits for one already going.
        let task = entries.withLock { entries -> Task<Void, Never>? in
            guard let entry = entries.open[id] else { return nil }
            if let running = entry.running { return running }
            let task = Task.detached {
                await entry.end()
                self.entries.withLock { $0.open[id] = nil }
            }
            entries.open[id]?.running = task
            return task
        }
        await task?.value
    }
}
