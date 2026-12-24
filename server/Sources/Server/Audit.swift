// The audit log: one JSON line per privileged action, append-only, readable by _mobilerig alone. Targets are
// package names, URLs or AVD names: never users, hosts or paths.
import Darwin
import Foundation

public final class AuditLog: @unchecked Sendable {
    private let path: String
    private let lock = NSLock()

    public init(path: String) {
        self.path = path
        let fd = open(path, O_WRONLY | O_CREAT | O_APPEND, 0o600)
        if fd >= 0 { close(fd) }
        chmod(path, 0o600)
    }

    public func record(_ action: String, _ target: String, ok: Bool, by: String? = nil) {
        let time = Date().ISO8601Format(Date.ISO8601FormatStyle(includingFractionalSeconds: true))
        let line = json(AuditRecord(t: time, action: action, target: target, ok: ok, by: by)) + Data("\n".utf8)
        lock.withLock {
            let fd = open(path, O_WRONLY | O_APPEND | O_CREAT, 0o600)
            guard fd >= 0 else {
                FileHandle.standardError.write(Data("mobilerigd: could not write the audit log (\(errno))\n".utf8))
                return
            }
            defer { close(fd) }
            _ = line.withUnsafeBytes { write(fd, $0.baseAddress, $0.count) }
        }
    }

    /// The last `count` entries, newest first; lines that don't fit the shape are skipped.
    public func recent(_ count: Int) -> [AuditRecord] {
        // Only the tail: the log only grows, and this runs on every Rigs poll.
        guard let handle = FileHandle(forReadingAtPath: path) else { return [] }
        defer { try? handle.close() }
        let size = (try? handle.seekToEnd()) ?? 0
        let from = size > 64 * 1024 ? size - 64 * 1024 : 0
        try? handle.seek(toOffset: from)
        var lines = ((try? handle.readToEnd()) ?? Data()).split(separator: 0x0A)
        if from > 0, !lines.isEmpty { lines.removeFirst() }  // it may be cut in half
        var out: [AuditRecord] = []
        for line in lines.reversed() {
            guard var record = try? JSONDecoder().decode(AuditRecord.self, from: Data(line)) else { continue }
            // Long URLs are cut for display rather than dropped.
            record.target = record.target.cut(to: 200)
            if record.fits { out.append(record) }
            if out.count >= count { break }
        }
        return out
    }
}
