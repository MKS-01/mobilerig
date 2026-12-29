// HTTP/1.1 and WebSocket, as much of each as the app uses, over Network.framework. Past the handshake a
// connection has its own thread and queue, so a slow request holds up nobody else's.
import CryptoKit
import Foundation
import Network

final class Listener: @unchecked Sendable {
    /// More than two Macs ever open, and room for the tunnels beside them: those never take a device window's place.
    private static let most = 64 + Tunnels.most + 2 * Tunnels.mostLinks
    /// Not through the handshake yet. Anyone can open these, so the oldest makes way.
    private static let mostArriving = 32 + Tunnels.mostLinks

    private let listener: NWListener
    private let lock = NSLock()
    private var open: [ObjectIdentifier: Connection] = [:]
    private var arriving: [Connection] = []
    var port: Int { Int(listener.port?.rawValue ?? 0) }
    /// It stopped by itself: the address went, for one. Guarded by `lock`.
    private var broken = false
    var isBroken: Bool { lock.withLock { broken } }

    /// Listens on `host` and nowhere else; throws when that address can't be had.
    init(host: String, port: Int, trust: Trust, isWireless: Bool = false, serve: @escaping @Sendable (Connection) -> Void) throws {
        let tcp = NWProtocolTCP.Options()
        tcp.noDelay = true
        let parameters = NWParameters(tls: trust.options(), tcp: tcp)
        parameters.requiredLocalEndpoint = .hostPort(host: NWEndpoint.Host(host), port: NWEndpoint.Port(integerLiteral: UInt16(port)))
        parameters.allowLocalEndpointReuse = true
        // Wi-Fi sends marked traffic ahead of the rest.
        if isWireless { parameters.serviceClass = .interactiveVideo }
        listener = try NWListener(using: parameters)

        let ready = DispatchSemaphore(value: 0)
        let failed = NSLock()
        var error: NWError?
        listener.stateUpdateHandler = { [weak self] state in
            switch state {
            case .ready:
                self?.lock.withLock { self?.broken = false }
                ready.signal()
            case .failed(let why), .waiting(let why):
                failed.withLock { error = why }
                self?.lock.withLock { self?.broken = true }
                ready.signal()
            default: break
            }
        }
        listener.newConnectionHandler = { [weak self] incoming in
            guard let self else { return incoming.cancel() }
            let connection = Connection(incoming, isWireless: isWireless)
            let oldest = self.lock.withLock {
                self.arriving.append(connection)
                return self.arriving.count > Self.mostArriving ? self.arriving.removeFirst() : nil
            }
            oldest?.drop()
            connection.start { [weak self] ready in
                guard let self else { return connection.drop() }
                let taken = self.lock.withLock {
                    self.arriving.removeAll { $0 === connection }
                    guard ready, self.open.count < Self.most else { return false }
                    self.open[ObjectIdentifier(connection)] = connection
                    return true
                }
                guard taken else { return connection.drop() }
                Thread.detachNewThread {
                    serve(connection)
                    connection.close()
                    _ = self.lock.withLock { self.open.removeValue(forKey: ObjectIdentifier(connection)) }
                }
            }
        }
        listener.start(queue: DispatchQueue(label: "mobilerig.listen"))
        let answered = ready.wait(timeout: .now() + 5) == .success
        if let error = failed.withLock({ error }) {
            listener.cancel()
            throw error
        }
        guard answered else {
            listener.cancel()
            throw NWError.posix(.ETIMEDOUT)
        }
    }

    func stop() {
        listener.cancel()
        for connection in lock.withLock({ Array(open.values) + arriving }) { connection.close() }
    }
}

/// One TLS connection, read in turn by its own thread.
final class Connection: @unchecked Sendable {
    private let nw: NWConnection
    private let queue = DispatchQueue(label: "mobilerig.connection", qos: .userInteractive)
    private var buffer = Data()
    private let lock = NSLock()
    private var inFlight = 0
    private var closed = false
    /// A lagging viewer gets no new frames long before this. Past it, the peer is not reading at all.
    private static let mostUnsent = 16 * 1024 * 1024

    let isWireless: Bool

    init(_ nw: NWConnection, isWireless: Bool = false) { (self.nw, self.isWireless) = (nw, isWireless) }

    var isClosed: Bool { lock.withLock { closed } }

    /// Ends it now, with nothing more sent.
    func drop() { nw.cancel() }

    /// Calls `then` once the handshake is over: false for a peer that fails it (unpaired, no
    /// certificate, old TLS) or takes too long. Nothing waits on it meanwhile.
    func start(_ then: @escaping @Sendable (Bool) -> Void) {
        var answered = false  // only on the queue
        nw.stateUpdateHandler = { state in
            let ready: Bool
            switch state {
            case .ready: ready = true
            case .failed, .cancelled, .waiting: ready = false
            default: return
            }
            if !answered {
                answered = true
                then(ready)
            }
        }
        nw.start(queue: queue)
        queue.asyncAfter(deadline: .now() + 5) { [weak nw] in
            if !answered { nw?.cancel() }
        }
    }

    /// Reads more into the buffer. False at the end, on an error or when `timeout` passed.
    private func fill(timeout: TimeInterval) -> Bool {
        let done = DispatchSemaphore(value: 0)
        var got: Data?
        nw.receive(minimumIncompleteLength: 1, maximumLength: 64 * 1024) { data, _, _, _ in
            got = data
            done.signal()
        }
        guard done.wait(timeout: .now() + timeout) == .success else {
            close()
            return false
        }
        guard let got, !got.isEmpty else { return false }
        buffer.append(got)
        return true
    }

    /// Exactly `count` bytes, or nil.
    func read(_ count: Int, timeout: TimeInterval) -> Data? {
        while buffer.count < count {
            guard fill(timeout: timeout) else { return nil }
        }
        let out = Data(buffer.prefix(count))
        buffer = Data(buffer.dropFirst(count))
        return out
    }

    /// Up to `count` bytes, as they come.
    func readSome(_ count: Int, timeout: TimeInterval) -> Data? {
        if buffer.isEmpty, !fill(timeout: timeout) { return nil }
        let out = Data(buffer.prefix(count))
        buffer = Data(buffer.dropFirst(out.count))
        return out
    }

    /// The bytes up to and including `end`, at most `limit` of them.
    func read(through end: Data, limit: Int, idle: TimeInterval) -> Data? {
        while true {
            if let found = buffer.range(of: end) {
                return read(buffer.distance(from: buffer.startIndex, to: found.upperBound), timeout: idle)
            }
            guard buffer.count < limit, fill(timeout: idle) else { return nil }
        }
    }

    /// Sends and waits: how a response goes out, so a large file is never all in memory.
    @discardableResult
    func write(_ data: Data) -> Bool {
        let done = DispatchSemaphore(value: 0)
        var failed = false
        nw.send(content: data, completion: .contentProcessed { error in
            failed = error != nil
            done.signal()
        })
        guard done.wait(timeout: .now() + 60) == .success else {
            close()
            return false
        }
        return !failed
    }

    /// Sends without waiting: the video path. `waiting` says how much has not gone yet.
    func enqueue(_ data: Data) {
        let room: Bool? = lock.withLock {
            guard !closed else { return nil }
            inFlight += data.count
            return inFlight <= Self.mostUnsent
        }
        guard let room else { return }
        guard room else { return close() }
        nw.send(content: data, completion: .contentProcessed { [weak self] error in
            guard let self else { return }
            self.lock.withLock { self.inFlight -= data.count }
            if error != nil { self.close() }
        })
    }

    var waiting: Int { lock.withLock { inFlight } }

    func close() {
        let first = lock.withLock {
            defer { closed = true }
            return !closed
        }
        guard first else { return }
        // After what is queued has gone, so a last word (a refusal, a close reason) is not lost.
        nw.send(content: nil, contentContext: .finalMessage, isComplete: true, completion: .contentProcessed { [nw] _ in nw.cancel() })
        queue.asyncAfter(deadline: .now() + 1) { [nw] in nw.cancel() }
    }
}

struct Request {
    let method: String
    let path: [String]
    let query: [String: String]
    let headers: [String: String]
    /// Nil when the request has no Content-Length.
    let length: Int?

    static let headLimit = 16 * 1024

    /// The next request on a connection, or nil when there is no other or it is malformed.
    static func read(from connection: Connection) -> Request? {
        guard let head = connection.read(through: Data("\r\n\r\n".utf8), limit: headLimit, idle: 60),
            head.count <= headLimit, let text = String(data: head, encoding: .utf8)
        else { return nil }
        return parse(text)
    }

    static func parse(_ head: String) -> Request? {
        var lines = head.components(separatedBy: "\r\n")
        let first = lines.removeFirst().split(separator: " ")
        guard first.count == 3, first[2].hasPrefix("HTTP/1.") else { return nil }
        var headers: [String: String] = [:]
        for line in lines where !line.isEmpty {
            guard let colon = line.firstIndex(of: ":") else { return nil }
            let name = line[..<colon].lowercased()
            // Two lengths, or two answers to who is asking, are not a request to guess at.
            guard headers[name] == nil else { return nil }
            headers[name] = line[line.index(after: colon)...].trimmingCharacters(in: .whitespaces)
        }
        // Only a stated length: the app never sends chunks.
        guard headers["transfer-encoding"] == nil else { return nil }
        var length: Int?
        if let stated = headers["content-length"] {
            guard matches(stated, #/[0-9]{1,12}/#), let n = Int(stated) else { return nil }
            length = n
        }
        let target = first[1].split(separator: "?", maxSplits: 1, omittingEmptySubsequences: false)
        var query: [String: String] = [:]
        for pair in target.count > 1 ? target[1].split(separator: "&") : [] {
            let parts = pair.split(separator: "=", maxSplits: 1, omittingEmptySubsequences: false)
            query[String(parts[0])] = parts.count > 1 ? String(parts[1]) : ""
        }
        return Request(
            method: String(first[0]), path: target[0].split(separator: "/").map(String.init), query: query,
            headers: headers, length: length)
    }
}

struct Response {
    var status: Int
    var type = "application/json;charset=utf-8"
    var body = Data()
    var file: String?

    static func json(_ value: some Encodable, status: Int = 200) -> Response {
        Response(status: status, body: Server.json(value))
    }
    static func failure(_ text: String, status: Int) -> Response {
        json(ActionReply(ok: false, text: Place.words(text)), status: status)
    }
    static let notFound = Response(status: 404, type: "text/plain", body: Data("not found".utf8))

    private static let words = [
        200: "OK", 400: "Bad Request", 404: "Not Found", 409: "Conflict", 411: "Length Required",
        413: "Content Too Large", 415: "Unsupported Media Type", 426: "Upgrade Required", 500: "Internal Server Error",
    ]

    /// False when the connection can't be used again.
    func send(on connection: Connection, keep: Bool) -> Bool {
        var size = body.count
        var handle: FileHandle?
        if let file {
            handle = FileHandle(forReadingAtPath: file)
            size = (try? FileManager.default.attributesOfItem(atPath: file)[.size] as? Int) ?? 0
        }
        defer { try? handle?.close() }
        let head =
            "HTTP/1.1 \(status) \(Self.words[status] ?? "OK")\r\nContent-Type: \(type)\r\nContent-Length: \(size)\r\n"
            + "Connection: \(keep ? "keep-alive" : "close")\r\n\r\n"
        guard connection.write(Data(head.utf8) + body) else { return false }
        while let handle, let piece = try? handle.read(upToCount: 256 * 1024), !piece.isEmpty {
            guard connection.write(piece) else { return false }
        }
        return keep
    }
}

/// What a viewer's frames go to; a test's stand-in has one too.
protocol FrameSink: AnyObject {
    /// Bytes handed over and not sent yet.
    var waiting: Int { get }
    func send(binary: Data)
    func send(text: String)
    func close(code: Int, reason: String)
}

final class WebSocket: FrameSink, @unchecked Sendable {
    private let connection: Connection
    private let lock = NSLock()
    private var closed = false

    private init(_ connection: Connection) { self.connection = connection }

    static func isAsked(for request: Request) -> Bool {
        request.method == "GET" && request.headers["upgrade"]?.lowercased() == "websocket" && request.headers["sec-websocket-key"] != nil
    }

    /// Answers the upgrade, or returns nil when the request is not one.
    static func accept(_ request: Request, on connection: Connection) -> WebSocket? {
        guard isAsked(for: request), let key = request.headers["sec-websocket-key"] else { return nil }
        let accept = Data(Insecure.SHA1.hash(data: Data((key + "258EAFA5-E914-47DA-95CA-C5AB0DC85B11").utf8))).base64EncodedString()
        connection.write(Data("HTTP/1.1 101 Switching Protocols\r\nUpgrade: websocket\r\nConnection: Upgrade\r\nSec-WebSocket-Accept: \(accept)\r\n\r\n".utf8))
        return WebSocket(connection)
    }

    private enum Op {
        static let text: UInt8 = 1, binary: UInt8 = 2, close: UInt8 = 8, ping: UInt8 = 9, pong: UInt8 = 10
    }

    /// Reads messages until the other end closes or breaks a rule. `message` gets whole messages only.
    func read(limit: Int, message: (_ data: Data, _ isText: Bool) -> Void) {
        // A pool for each message: this thread lives as long as the window is open.
        while !lock.withLock({ closed }), autoreleasepool(invoking: { readOne(limit: limit, message: message) }) {}
    }

    /// False once the socket is over.
    private func readOne(limit: Int, message: (_ data: Data, _ isText: Bool) -> Void) -> Bool {
        // The app pings every second: two silent minutes is a Mac that went without saying.
        guard let head = connection.read(2, timeout: 120) else { return false }
        let first = head[head.startIndex], second = head[head.startIndex + 1]
        let op = first & 0x0F
        // No fragments and no extensions: the app sends neither, and an unmasked client is broken.
        guard first & 0xF0 == 0x80, second & 0x80 != 0 else { return end(1002, "not supported") }
        var length = Int(second & 0x7F)
        if length >= 126 {
            guard let more = connection.read(length == 126 ? 2 : 8, timeout: 10) else { return false }
            length = more.reduce(0) { min($0 << 8 | Int($1), Int(Int32.max)) }
        }
        guard length <= limit else { return end(1009, "message too large") }
        // Control frames are short by the standard, and a pong sends one back.
        guard op < Op.close || length <= 125 else { return end(1002, "not supported") }
        guard let mask = connection.read(4, timeout: 10), var payload = connection.read(length, timeout: 10) else { return false }
        payload.withUnsafeMutableBytes { raw in
            let key = Array(mask)
            for i in 0..<raw.count { raw[i] ^= key[i & 3] }
        }
        switch op {
        case Op.text: message(payload, true)
        case Op.binary: message(payload, false)
        case Op.ping: frame(Op.pong, payload)
        case Op.pong: break
        case Op.close: return end(1000, "")
        default: return end(1002, "not supported")
        }
        return true
    }

    private func end(_ code: Int, _ reason: String) -> Bool {
        close(code: code, reason: reason)
        return false
    }

    static func header(op: UInt8, length: Int) -> Data {
        var head = Data([0x80 | op])
        if length < 126 {
            head.append(UInt8(length))
        } else if length < 65536 {
            head.append(126)
            head.append(contentsOf: [UInt8(length >> 8), UInt8(length & 0xFF)])
        } else {
            head.append(127)
            withUnsafeBytes(of: UInt64(length).bigEndian) { head.append(contentsOf: $0) }
        }
        return head
    }

    private func frame(_ op: UInt8, _ payload: Data) {
        guard !lock.withLock({ closed }) else { return }
        connection.enqueue(Self.header(op: op, length: payload.count) + payload)
    }

    var waiting: Int { connection.waiting }
    func send(binary: Data) { frame(Op.binary, binary) }
    func send(text: String) { frame(Op.text, Data(text.utf8)) }

    /// Returns once it is on its way, so whoever makes the bytes goes no faster than the link. False when the socket is over.
    func sendAndWait(binary: Data) -> Bool {
        guard !lock.withLock({ closed }) else { return false }
        return connection.write(Self.header(op: Op.binary, length: binary.count) + binary)
    }

    func close(code: Int, reason: String) {
        frame(Op.close, Data([UInt8(code >> 8), UInt8(code & 0xFF)]) + Data(reason.utf8.prefix(120)))
        lock.withLock { closed = true }
        connection.close()
    }
}
