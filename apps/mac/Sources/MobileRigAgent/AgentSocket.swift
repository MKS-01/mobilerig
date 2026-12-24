import Foundation

/// Where an agent on this Mac reaches the app: a Unix socket only this account can open. No network port.
public final class AgentSocket: @unchecked Sendable {
    public struct Failure: Error {}

    /// Every agent session holds one connection open for as long as it runs.
    private static let most = 32

    private let path: String
    private let server: AgentServer
    private let listener: Int32
    private let lock = NSLock()
    private var clients: Set<Int32> = []
    private var isClosed = false

    public init(path: String, server: AgentServer) throws {
        (self.path, self.server) = (path, server)
        let folder = URL(filePath: path).deletingLastPathComponent().path
        try FileManager.default.createDirectory(atPath: folder, withIntermediateDirectories: true)
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: folder)
        var address = sockaddr_un()
        address.sun_family = sa_family_t(AF_UNIX)
        let bytes = Array(path.utf8)
        // A socket that answers belongs to another copy of the app: taking it would cut that one off.
        guard bytes.count < MemoryLayout.size(ofValue: address.sun_path), !Self.isAnswered(address, bytes) else { throw Failure() }
        withUnsafeMutableBytes(of: &address.sun_path) { $0.copyBytes(from: bytes) }
        unlink(path)
        listener = socket(AF_UNIX, SOCK_STREAM, 0)
        let bound = withUnsafePointer(to: &address) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { bind(listener, $0, socklen_t(MemoryLayout<sockaddr_un>.size)) }
        }
        guard listener >= 0, bound == 0, chmod(path, 0o600) == 0, listen(listener, Int32(Self.most)) == 0 else {
            Darwin.close(listener)
            throw Failure()
        }
        Thread.detachNewThread { [self] in accepting() }
    }

    private static func isAnswered(_ empty: sockaddr_un, _ path: [UInt8]) -> Bool {
        var address = empty
        withUnsafeMutableBytes(of: &address.sun_path) { $0.copyBytes(from: path) }
        let probe = socket(AF_UNIX, SOCK_STREAM, 0)
        defer { Darwin.close(probe) }
        return withUnsafePointer(to: &address) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { connect(probe, $0, socklen_t(MemoryLayout<sockaddr_un>.size)) }
        } == 0
    }

    /// Ends every connection at once.
    public func close() {
        lock.withLock {
            guard !isClosed else { return }
            isClosed = true
            for client in clients { shutdown(client, SHUT_RDWR) }
            unlink(path)
        }
    }

    private func accepting() {
        defer { Darwin.close(listener) }
        while !lock.withLock({ isClosed }) {
            // Looked at again every fifth of a second: closing does not wake a waiting accept.
            var waiting = pollfd(fd: listener, events: Int16(POLLIN), revents: 0)
            guard poll(&waiting, 1, 200) > 0 else { continue }
            let client = accept(listener, nil, nil)
            guard client >= 0 else { continue }
            var (user, group) = (uid_t.max, gid_t.max)
            let isWelcome = getpeereid(client, &user, &group) == 0 && user == getuid()
                && lock.withLock { !isClosed && clients.count < Self.most && clients.insert(client).inserted }
            guard isWelcome else {
                Darwin.close(client)
                continue
            }
            var on: Int32 = 1
            // It fails for a caller that has already hung up, and writing to one without it ends the app.
            guard setsockopt(client, SOL_SOCKET, SO_NOSIGPIPE, &on, socklen_t(MemoryLayout<Int32>.size)) == 0 else {
                _ = lock.withLock { clients.remove(client) }
                Darwin.close(client)
                continue
            }
            Thread.detachNewThread { [self] in serve(client) }
        }
    }

    /// One message at a time, so two actions never overlap on a connection.
    private func serve(_ client: Int32) {
        defer {
            _ = lock.withLock { clients.remove(client) }
            Darwin.close(client)
        }
        var pending = Data()
        var buffer = [UInt8](repeating: 0, count: 16 * 1024)
        while true {
            let n = read(client, &buffer, buffer.count)
            guard n > 0 else { return }
            pending.append(contentsOf: buffer[0..<n])
            while let end = pending.firstIndex(of: 10) {
                let line = Data(pending[pending.startIndex..<end])
                pending = Data(pending[pending.index(after: end)...])
                // Switched off: what was already read is not acted on.
                guard !lock.withLock({ isClosed }) else { return }
                guard !line.isEmpty else { continue }
                guard send(answer(line), to: client) else { return }
            }
            // A line that never ends is not one of ours.
            guard pending.count <= AgentServer.lineLimit else { return }
        }
    }

    /// Waits on this connection's own thread, never on one the app's tasks share.
    private func answer(_ line: Data) -> Data {
        final class Box: @unchecked Sendable { var reply = Data() }
        let (box, done) = (Box(), DispatchSemaphore(value: 0))
        Task { [server] in
            box.reply = await server.reply(to: line) ?? Data()
            done.signal()
        }
        done.wait()
        return box.reply
    }

    private func send(_ data: Data, to client: Int32) -> Bool {
        data.withUnsafeBytes { raw in
            var at = 0
            while at < raw.count {
                let n = write(client, raw.baseAddress! + at, raw.count - at)
                if n <= 0 { return false }
                at += n
            }
            return true
        }
    }
}
