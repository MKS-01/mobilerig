// A dev server on the Mac, reached from this rig's devices as localhost. The rig listens on loopback and names each
// connection by a random id; the Mac opens a WebSocket for it, so it never listens and alone says where the bytes go.

import Darwin
import Foundation

/// Every port a Mac has open here. Its lock is its own: no device's picture waits on it.
final class Tunnels: @unchecked Sendable {
    /// Four for each of two Macs.
    static let most = 4 * defaultMaxMacs
    /// Connections in all, those the Mac has not picked up yet included.
    static let mostLinks = 32
    /// A test makes it shorter.
    var pickUpSeconds = 10.0

    struct Refusal: Error { let text: String }

    private let lock = NSLock()
    /// One port is opened at a time, or two could both find it free.
    private let opening = NSLock()
    private var tunnels: [Tunnel] = []
    private var links: [String: Link] = [:]

    var ports: Set<Int> { Set(lock.withLock { tunnels }.map(\.port)) }

    /// Nil for a port that is not a dev server's to have: the system's, or one the rig itself uses.
    static func port(_ text: String?, except own: [Int] = []) -> Int? {
        guard let text, matches(text, #/[1-9][0-9]{3,4}/#), let port = Int(text), (1024...65535).contains(port) else { return nil }
        // adb, the emulators' consoles, adb ports and gRPC (Avds.swift), mobilerigd and pairing.
        let taken = [5037...5037, 5554...5683, 7412...7413, 8554...8682]
        return taken.contains { $0.contains(port) } || own.contains(port) ? nil : port
    }

    /// `listens` is false on the Mac you work on: its devices are beside the dev server, which holds the port itself.
    func open(
        _ port: Int, by: String?, listens: Bool, arrived: @escaping @Sendable (String) -> Void, ended: @escaping @Sendable (String) -> Void
    ) throws(Refusal) -> Tunnel {
        opening.lock()
        defer { opening.unlock() }
        // A Mac whose cable was pulled comes back before the rig has noticed that it went.
        if let by, let old = lock.withLock({ tunnels.first { $0.port == port && $0.by == by } }) {
            close(old)
            old.ended("opened again")
        }
        let (isTaken, isFull) = lock.withLock { (tunnels.contains { $0.port == port }, tunnels.count >= Self.most) }
        guard !isTaken else { throw Refusal(text: "Another Mac is using port \(port) on this rig.") }
        guard !isFull else { throw Refusal(text: "Too many ports are open on this rig.") }
        var socket: Int32?
        if listens {
            guard !Loopback.answers(port), let fd = Loopback.listen(port) else {
                throw Refusal(text: "Port \(port) is in use on this rig.")
            }
            socket = fd
        }
        let tunnel = Tunnel(port: port, by: by, socket: socket, ended: ended) { [weak self] fd, tunnel in
            if let self { self.arrive(fd, tunnel, arrived) } else { Darwin.close(fd) }
        }
        lock.withLock { tunnels.append(tunnel) }
        return tunnel
    }

    private func arrive(_ fd: Int32, _ tunnel: Tunnel, _ arrived: @Sendable (String) -> Void) {
        let link = Link(fd, of: tunnel)
        let isIn = lock.withLock {
            guard links.count < Self.mostLinks, tunnels.contains(where: { $0 === tunnel }) else { return false }
            links[link.id] = link
            return true
        }
        guard isIn else { return link.end() }
        arrived(link.id)
        DispatchQueue.global().asyncAfter(deadline: .now() + pickUpSeconds) { [weak self, weak link] in
            if let self, let link, link.claim() { self.drop(link) }
        }
    }

    /// The connection behind an id, once. The id is the only proof that the rig asked for it.
    func pickUp(_ id: String) -> Link? {
        guard matches(id, #/[0-9a-f]{32}/#), let link = lock.withLock({ links[id] }), link.claim() else { return nil }
        return link
    }

    /// Copies both ways until either end is done with it.
    func carry(_ link: Link, over socket: WebSocket) {
        link.carry(over: socket)
        _ = lock.withLock { links.removeValue(forKey: link.id) }
    }

    /// For one that was claimed and is not going to be carried.
    func drop(_ link: Link) {
        link.finish()
        _ = lock.withLock { links.removeValue(forKey: link.id) }
    }

    /// Its port is free again when this returns, and its connections are ending.
    func close(_ tunnel: Tunnel) {
        tunnel.stopListening()
        let mine = lock.withLock {
            tunnels.removeAll { $0 === tunnel }
            let mine = links.values.filter { $0.tunnel === tunnel }
            // One still waiting ends here; one being carried takes itself out.
            for link in mine where !link.isClaimed { links[link.id] = nil }
            return mine
        }
        for link in mine { link.end() }
    }

    func closeAll(_ why: String) {
        for tunnel in lock.withLock({ tunnels }) {
            close(tunnel)
            tunnel.ended(why)
        }
    }
}

/// One port of the Mac's, for as long as the Mac's WebSocket for it is open.
final class Tunnel: @unchecked Sendable {
    let port: Int
    let by: String?
    /// Tells the Mac that the rig ended it.
    let ended: @Sendable (String) -> Void
    private let source: DispatchSourceRead?
    private let isClosed = DispatchSemaphore(value: 0)
    private let lock = NSLock()
    private var isStarted = false, isStopped = false

    init(
        port: Int, by: String?, socket: Int32?, ended: @escaping @Sendable (String) -> Void,
        accepted: @escaping @Sendable (Int32, Tunnel) -> Void
    ) {
        (self.port, self.by, self.ended) = (port, by, ended)
        source = socket.map { DispatchSource.makeReadSource(fileDescriptor: $0, queue: DispatchQueue(label: "mobilerig.tunnel")) }
        guard let source, let socket else { return }
        source.setEventHandler { [weak self] in
            // Looked at each time: a program that never stops connecting must not hold up the end.
            while let self, !self.isOver, let fd = Loopback.accept(socket) {
                accepted(fd, self)
            }
        }
        source.setCancelHandler { [isClosed] in
            Darwin.close(socket)
            isClosed.signal()
        }
    }

    /// Connections wait in the kernel until this, so that `ready` is the first thing the Mac hears.
    func start() {
        lock.withLock {
            guard !isStarted, !isStopped else { return }
            isStarted = true
            source?.activate()
        }
    }

    private var isOver: Bool { lock.withLock { isStopped } }

    /// Never on the source's own queue: it waits for it.
    func stopListening() {
        guard let source else { return }
        lock.withLock {
            guard !isStopped else { return }
            isStopped = true
            source.cancel()
            // One that never ran has to, for its cancel handler to close the socket.
            if !isStarted { source.activate() }
        }
        // Passed on, for anyone else who waits.
        isClosed.wait()
        isClosed.signal()
    }
}

/// One connection of a device's, from when it arrives until both ends are done.
final class Link: @unchecked Sendable {
    let id: String
    let tunnel: Tunnel
    private let fd: Int32
    private let lock = NSLock()
    private var socket: WebSocket?
    private var claimed = false, isEnded = false, isOver = false
    private var deviceDone = false, macDone = false

    init(_ fd: Int32, of tunnel: Tunnel) {
        (self.fd, self.tunnel) = (fd, tunnel)
        // Swift's own generator is the system's secure one.
        id = (0..<4).map { _ in String(format: "%08x", UInt32.random(in: .min ... .max)) }.joined()
    }

    var isClaimed: Bool { lock.withLock { claimed } }

    /// True once, and not after it ended: whoever gets it closes the connection.
    func claim() -> Bool {
        lock.withLock {
            guard !claimed, !isOver else { return false }
            claimed = true
            return true
        }
    }

    func end() {
        lock.withLock {
            guard !isOver else { return }
            isEnded = true
            if claimed {
                // First, or the end of the bytes would be told as if the device had finished.
                socket?.close(code: 1001, reason: "the tunnel closed")
                shutdown(fd, SHUT_RDWR)
            } else {
                isOver = true
                Darwin.close(fd)
            }
        }
    }

    /// Only by who claimed it, with nothing reading or writing any more.
    func finish() {
        lock.withLock {
            guard !isOver else { return }
            isOver = true
            Darwin.close(fd)
        }
    }

    /// Each side reads only as fast as the other takes it: nothing piles up here.
    func carry(over socket: WebSocket) {
        let isLate = lock.withLock {
            self.socket = socket
            return isEnded
        }
        if isLate { socket.close(code: 1001, reason: "the tunnel closed") }
        let isRead = DispatchSemaphore(value: 0)
        Thread.detachNewThread { [self] in
            while autoreleasepool(invoking: { sendOne(to: socket) }) {}
            isRead.signal()
        }
        socket.read(limit: Limits.tunnelMessageBytes) { [self] data, isText in
            guard !isText else { return socket.close(code: 1008, reason: "tunnel messages are binary") }
            if data.isEmpty {
                shutdown(fd, SHUT_WR)
                done(\.macDone, socket)
            } else if !Loopback.write(data, to: fd) {
                socket.close(code: 1011, reason: "cut off")
            }
        }
        shutdown(fd, SHUT_RDWR)
        isRead.wait()
        finish()
    }

    /// False when the device has no more to say.
    private func sendOne(to socket: WebSocket) -> Bool {
        var piece = Data(count: Limits.tunnelMessageBytes)
        var got = 0
        repeat { got = piece.withUnsafeMutableBytes { Darwin.read(fd, $0.baseAddress, $0.count) } } while got < 0 && errno == EINTR
        guard got >= 0 else {
            socket.close(code: 1011, reason: "cut off")
            return false
        }
        // An empty one says that this side has finished; the other may still be sending.
        guard socket.sendAndWait(binary: piece.prefix(got)) else { return false }
        if got == 0 { done(\.deviceDone, socket) }
        return got > 0
    }

    private func done(_ side: ReferenceWritableKeyPath<Link, Bool>, _ socket: WebSocket) {
        let isBoth = lock.withLock {
            self[keyPath: side] = true
            return deviceDone && macDone
        }
        if isBoth { socket.close(code: 1000, reason: "") }
    }
}

/// Plain sockets on 127.0.0.1, and nowhere else.
private enum Loopback {
    private static func withAddress<T>(_ port: Int, _ body: (UnsafePointer<sockaddr>, socklen_t) -> T) -> T {
        var address = sockaddr_in()
        address.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        address.sin_family = sa_family_t(AF_INET)
        address.sin_port = in_port_t(port).bigEndian
        address.sin_addr.s_addr = INADDR_LOOPBACK.bigEndian
        return withUnsafePointer(to: &address) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { body($0, socklen_t(MemoryLayout<sockaddr_in>.size)) }
        }
    }

    private static func withAddress6<T>(_ port: Int, _ body: (UnsafePointer<sockaddr>, socklen_t) -> T) -> T {
        var address = sockaddr_in6()
        address.sin6_len = UInt8(MemoryLayout<sockaddr_in6>.size)
        address.sin6_family = sa_family_t(AF_INET6)
        address.sin6_port = in_port_t(port).bigEndian
        address.sin6_addr = in6addr_loopback
        return withUnsafePointer(to: &address) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { body($0, socklen_t(MemoryLayout<sockaddr_in6>.size)) }
        }
    }

    /// Someone is there already. Asked first, because macOS lets 127.0.0.1 be taken from under a program that
    /// listens on every address, and a device's `localhost` may mean ::1.
    static func answers(_ port: Int) -> Bool {
        func tries(_ family: Int32, _ connect: (Int32) -> Int32) -> Bool {
            let fd = socket(family, SOCK_STREAM, 0)
            guard fd >= 0 else { return false }
            defer { Darwin.close(fd) }
            _ = fcntl(fd, F_SETFD, FD_CLOEXEC)
            _ = fcntl(fd, F_SETFL, O_NONBLOCK)
            if connect(fd) == 0 { return true }
            guard errno == EINPROGRESS else { return false }
            var waiting = pollfd(fd: fd, events: Int16(POLLOUT), revents: 0)
            // Loopback answers or refuses at once: one that does neither is there and busy.
            guard poll(&waiting, 1, 1000) > 0 else { return true }
            var error: Int32 = 0, size = socklen_t(MemoryLayout<Int32>.size)
            return getsockopt(fd, SOL_SOCKET, SO_ERROR, &error, &size) == 0 && error == 0
        }
        return tries(AF_INET) { fd in withAddress(port) { connect(fd, $0, $1) } }
            || tries(AF_INET6) { fd in withAddress6(port) { connect(fd, $0, $1) } }
    }

    static func listen(_ port: Int) -> Int32? {
        let fd = socket(AF_INET, SOCK_STREAM, 0)
        guard fd >= 0 else { return nil }
        _ = fcntl(fd, F_SETFD, FD_CLOEXEC)
        _ = fcntl(fd, F_SETFL, O_NONBLOCK)
        // Or the port stays taken for a while after its last connections.
        set(fd, SOL_SOCKET, SO_REUSEADDR, Int32(1))
        guard withAddress(port, { bind(fd, $0, $1) }) == 0, Darwin.listen(fd, 32) == 0 else {
            Darwin.close(fd)
            return nil
        }
        return fd
    }

    /// The next one waiting, or nil.
    static func accept(_ listening: Int32) -> Int32? {
        let fd = Darwin.accept(listening, nil, nil)
        guard fd >= 0 else { return nil }
        _ = fcntl(fd, F_SETFD, FD_CLOEXEC)
        // It takes after the listening one, and each of these has threads that may wait.
        _ = fcntl(fd, F_SETFL, 0)
        set(fd, SOL_SOCKET, SO_NOSIGPIPE, Int32(1))
        set(fd, IPPROTO_TCP, TCP_NODELAY, Int32(1))
        // As long as a write to the Mac may take.
        set(fd, SOL_SOCKET, SO_SNDTIMEO, timeval(tv_sec: 60, tv_usec: 0))
        return fd
    }

    static func write(_ data: Data, to fd: Int32) -> Bool {
        data.withUnsafeBytes { bytes in
            var sent = 0
            while sent < bytes.count {
                let n = Darwin.write(fd, bytes.baseAddress! + sent, bytes.count - sent)
                if n < 0 && errno == EINTR { continue }
                guard n > 0 else { return false }
                sent += n
            }
            return true
        }
    }

    private static func set<T>(_ fd: Int32, _ level: Int32, _ option: Int32, _ value: T) {
        withUnsafePointer(to: value) { _ = setsockopt(fd, level, option, $0, socklen_t(MemoryLayout<T>.size)) }
    }
}

extension Daemon {
    /// `/v1/tunnel?port=`: refusals come as a close reason, which a WebSocket client can read, unlike a body.
    func openTunnel(_ request: Request, by: String?, on connection: Connection) {
        guard let socket = WebSocket.accept(request, on: connection) else { return expectSocket(connection) }
        guard let port = Tunnels.port(request.query["port"], except: ports) else {
            // Without what was asked for: it can be any text.
            o.audit?.record("tunnel.open", "a port that is not allowed", ok: false, by: by)
            return socket.close(code: 1008, reason: "That port can't be opened.")
        }
        let target = "port \(port)"
        if o.paused() {
            _ = refusePaused(by, "tunnel.open", target)
            return socket.close(code: 1008, reason: pausedText)
        }
        let tunnel: Tunnel
        do {
            tunnel = try tunnels.open(
                port, by: by, listens: !o.isLocal, arrived: { socket.send(text: Outgoing.open($0)) },
                ended: { socket.close(code: 1001, reason: $0) })
        } catch {
            o.audit?.record("tunnel.open", target, ok: false, by: by)
            return socket.close(code: 1008, reason: Place.words(error.text))
        }
        o.audit?.record("tunnel.open", target, ok: true, by: by)
        socket.send(text: Outgoing.ready)
        tunnel.start()
        socket.read(limit: Limits.controlMessageBytes) { _, _ in socket.close(code: 1008, reason: "nothing is sent here") }
        tunnels.close(tunnel)
        o.audit?.record("tunnel.close", target, ok: true, by: by)
    }

    /// `/v1/tunnel/<id>`: the Mac picks up one connection.
    func pickUpTunnel(_ id: String, _ request: Request, on connection: Connection) {
        guard WebSocket.isAsked(for: request) else { return expectSocket(connection) }
        guard let link = tunnels.pickUp(id) else {
            _ = Response.notFound.send(on: connection, keep: false)
            return
        }
        guard let socket = WebSocket.accept(request, on: connection) else { return tunnels.drop(link) }
        tunnels.carry(link, over: socket)
    }

    func expectSocket(_ connection: Connection) {
        _ = Response(status: 426, type: "text/plain", body: Data("expected a WebSocket upgrade".utf8)).send(on: connection, keep: false)
    }
}
