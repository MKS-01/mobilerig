// For work that takes time: a slow read that many callers share, and something that may be set only after its session closed.
import Darwin
import Foundation

/// One read shared by its callers, at most one at a time. `simctl` takes 20 s and more while a
/// simulator boots, so once there is an answer a slow read does not hold anyone up: they get it.
final class Shared<Value: Sendable>: @unchecked Sendable {
    private let age: TimeInterval
    private let patience: TimeInterval
    private let read: @Sendable () -> Value?
    private let changed = NSCondition()
    private var last: (value: Value, at: Date)?
    private var reading = false
    private var done = 0

    init(age: TimeInterval, patience: TimeInterval = 1, read: @escaping @Sendable () -> Value?) {
        (self.age, self.patience, self.read) = (age, patience, read)
    }

    /// A read that fails keeps the last answer.
    func get() -> Value? {
        changed.lock()
        defer { changed.unlock() }
        if let last, Date().timeIntervalSince(last.at) <= age { return last.value }
        let wanted = done + 1
        begin()
        let limit = last == nil ? Date.distantFuture : Date() + patience
        while done < wanted {
            if !changed.wait(until: limit) { break }
        }
        return last?.value
    }

    /// A read begun from now on, for a caller that has just changed something.
    func fresh() {
        changed.lock()
        defer { changed.unlock() }
        while reading { changed.wait() }
        let wanted = done + 1
        begin()
        while done < wanted { changed.wait() }
    }

    func drop() {
        changed.lock()
        last?.at = .distantPast
        changed.unlock()
    }

    /// With the lock held.
    private func begin() {
        guard !reading else { return }
        reading = true
        Thread.detachNewThread { [self] in
            let value = read()
            changed.lock()
            if let value { last = (value, Date()) }
            reading = false
            done += 1
            changed.broadcast()
            changed.unlock()
        }
    }
}

/// Something set once a session starts and taken when it closes, whichever comes first.
final class Held<Value>: @unchecked Sendable {
    private let lock = NSLock()
    private var value: Value?
    private var over = false
    private var late: ((Value) -> Void)?

    init(ifLate: ((Value) -> Void)? = nil) { late = ifLate }

    func set(_ new: Value?) {
        let tooLate = lock.withLock {
            if !over { value = new }
            return over
        }
        if tooLate, let new { (late ?? { ($0 as? Child)?.signalGroup(SIGKILL) })(new) }
    }

    func end() -> Value? {
        lock.withLock {
            over = true
            defer { value = nil }
            return value
        }
    }
}
