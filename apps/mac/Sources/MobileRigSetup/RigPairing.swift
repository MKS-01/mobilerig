import Foundation
import MobileRigShared
import Network
import Security

/// The rig's side of pairing: open for two minutes, to one Mac at a time, until one is paired or it closes.
/// It is the only place the app ever listens, and only on a Mac that is a rig.
public actor RigPairing {
    public enum Event: Sendable, Equatable {
        /// A Mac shows its code. The person has this many tries, and just used one if it was wrong.
        case asks(mac: String, triesLeft: Int, wasWrong: Bool)
        /// The Mac went away before a code was typed.
        case waiting
        case ended(Ending)
    }

    public enum Ending: Sendable, Equatable { case paired(String), expired, tooManyTries, failed(String), stopped }

    /// Ends after `.ended`.
    public nonisolated let events: AsyncStream<Event>
    private let tell: AsyncStream<Event>.Continuation

    private struct Session {
        let connection: NWConnection
        let nonce = Pairing.nonce()
        var mac: PairMac?
        /// Set once both nonces have crossed.
        var code: String?
        /// The last wrong code typed for this one.
        var refused: String?
        var stall: Task<Void, Never>?
    }

    private let rig: PairRig
    private let identity: SecIdentity
    private let accept: @Sendable (PairMac) async throws -> Void
    private let refused: @Sendable (String) -> Void
    private var listeners: [NWListener] = []
    private var session: Session?
    private var timer: Task<Void, Never>?
    private var handedOut = 0
    private var wrong = 0
    private var isOver = false
    /// Set while the right code's Mac is being let in.
    private var accepting: Task<Void, Never>?
    private var ending: Ending?
    private let queue = DispatchQueue(label: "pairing")

    /// - Parameters:
    ///   - identity: made for this window and thrown away after it.
    ///   - accept: lets the Mac in. Called only after the right code, and once at most.
    ///   - refused: called with the Mac's name for every wrong code, and once if reconnects close pairing.
    public init(
        rig: PairRig, identity: SecIdentity,
        accept: @escaping @Sendable (PairMac) async throws -> Void, refused: @escaping @Sendable (String) -> Void
    ) {
        (self.rig, self.identity, self.accept, self.refused) = (rig, identity, accept, refused)
        (events, tell) = AsyncStream.makeStream()
    }

    /// Listens on these addresses only: a wildcard is refused.
    public func open(on addresses: [String], port: UInt16 = UInt16(Endpoints.Port.pairing), for window: Duration = Pairing.window) async throws {
        let addresses = addresses.compactMap { IPv4Address($0) }.filter { $0 != .any }
        guard !addresses.isEmpty, listeners.isEmpty, !isOver else { throw NWError.posix(.EADDRNOTAVAIL) }
        do {
            for address in addresses {
                let parameters = try self.parameters()
                parameters.requiredLocalEndpoint = .hostPort(host: .ipv4(address), port: .init(rawValue: port)!)
                parameters.allowLocalEndpointReuse = true
                let listener = try NWListener(using: parameters)
                listener.newConnectionHandler = { [weak self] connection in Task { await self?.take(connection) } }
                listeners.append(listener)
                try await start(listener)
            }
        } catch {
            listeners.forEach { $0.cancel() }
            listeners = []
            throw error
        }
        timer = Task { [weak self] in
            try? await Task.sleep(for: window)
            guard !Task.isCancelled else { return }
            await self?.expire()
        }
    }

    /// How it ended. A Mac that is already being let in can't be taken back, so this waits and says so.
    @discardableResult
    public func stop() async -> Ending {
        await accepting?.value
        await finish(.stopped)
        return ending ?? .stopped
    }

    /// What the person typed.
    public func type(_ typed: String) async {
        guard let now = session, let mac = now.mac, let code = now.code, !isOver, accepting == nil else { return }
        let typed = typed.filter { !$0.isWhitespace }
        guard Pairing.same(typed, code) else {
            // Sent twice, by a second press of Return, it is still one try.
            guard typed != now.refused else { return }
            session?.refused = typed
            wrong += 1
            refused(mac.name)
            guard wrong >= Pairing.tries else {
                tell.yield(.asks(mac: mac.name, triesLeft: Pairing.tries - wrong, wasWrong: true))
                return
            }
            send(.result(ok: false, text: "Too many wrong codes."), on: now.connection)
            return await finish(.tooManyTries)
        }
        // The window must not close halfway through letting the Mac in.
        timer?.cancel()
        let task = Task { await letIn(mac, on: now.connection) }
        accepting = task
        await task.value
    }

    private func letIn(_ mac: PairMac, on connection: NWConnection) async {
        do {
            try await accept(mac)
            send(.result(ok: true, text: "Paired."), on: connection)
            await finish(.paired(mac.name))
        } catch {
            send(.result(ok: false, text: "The rig could not finish pairing."), on: connection)
            await finish(.failed(error.localizedDescription))
        }
    }

    // MARK: Listening

    private func parameters() throws -> NWParameters {
        guard let identity = sec_identity_create(identity) else { throw NWError.tls(errSSLBadCert) }
        let tls = NWProtocolTLS.Options()
        sec_protocol_options_set_local_identity(tls.securityProtocolOptions, identity)
        sec_protocol_options_set_min_tls_protocol_version(tls.securityProtocolOptions, .TLSv13)
        let socket = NWProtocolWebSocket.Options()
        socket.maximumMessageSize = Pairing.maxBytes
        // The app never sends an Origin; a web page always does.
        socket.setClientRequestHandler(queue) { [weak self] _, headers in
            guard headers.contains(where: { $0.name.lowercased() == "origin" }) else { return .init(status: .accept, subprotocol: nil) }
            Task { await self?.dropPage() }
            return .init(status: .reject, subprotocol: nil)
        }
        let parameters = NWParameters(tls: tls)
        parameters.defaultProtocolStack.applicationProtocols.insert(socket, at: 0)
        return parameters
    }

    private func start(_ listener: NWListener) async throws {
        let states = AsyncStream<NWListener.State> { continuation in
            listener.stateUpdateHandler = { continuation.yield($0) }
        }
        listener.start(queue: queue)
        for await state in states {
            switch state {
            case .ready: return
            case .failed(let error), .waiting(let error): throw error
            case .cancelled: throw CancellationError()
            default: continue
            }
        }
    }

    // MARK: One Mac

    /// One at a time: the others are dropped and keep trying until the place is free.
    private func take(_ connection: NWConnection) {
        guard session == nil, !isOver else { return connection.cancel() }
        session = Session(connection: connection)
        connection.stateUpdateHandler = { [weak self] state in
            switch state {
            case .failed, .cancelled, .waiting: Task { await self?.left(connection) }
            default: break
            }
        }
        // One that stalls before its code must not hold the place.
        session?.stall = Task {
            try? await Task.sleep(for: .seconds(10))
            if !Task.isCancelled { connection.cancel() }
        }
        connection.start(queue: queue)
        listen(to: connection)
    }

    /// A refused connection stays open by itself, and would hold the place.
    private func dropPage() {
        if session?.mac == nil { session?.connection.cancel() }
    }

    private func listen(to connection: NWConnection) {
        connection.receiveMessage { [weak self] data, context, _, error in
            let kind = context?.protocolMetadata(definition: NWProtocolWebSocket.definition) as? NWProtocolWebSocket.Metadata
            let text = kind?.opcode == .text ? data.map { String(decoding: $0, as: UTF8.self) } : nil
            let isGone = error != nil || kind == nil || kind?.opcode == .close
            Task { await self?.heard(isGone ? nil : text ?? "", from: connection) }
        }
    }

    /// The rig's nonce goes out only after the Mac's has come in. Never change that order.
    private func heard(_ text: String?, from connection: NWConnection) {
        guard var now = session, now.connection === connection, !isOver else { return connection.cancel() }
        switch text.flatMap(PairMessage.init(json:)) {
        case .hello(let mac) where now.mac == nil:
            now.mac = mac
            session = now
            send(.offer(rig, commit: Pairing.commitment(mac, rig, rigNonce: now.nonce)), on: connection)
        case .nonce(let theirs) where now.code == nil && now.mac != nil:
            let mac = now.mac!
            now.stall?.cancel()
            now.code = Pairing.code(mac, rig, macNonce: theirs, rigNonce: now.nonce)
            session = now
            handedOut += 1
            send(.reveal(now.nonce), on: connection)
            tell.yield(.asks(mac: mac.name, triesLeft: Pairing.tries - wrong, wasWrong: false))
        default:
            return connection.cancel()
        }
        listen(to: connection)
    }

    private func send(_ message: PairMessage, on connection: NWConnection) {
        let context = NWConnection.ContentContext(identifier: "pair", metadata: [NWProtocolWebSocket.Metadata(opcode: .text)])
        connection.send(content: Data(message.json.utf8), contentContext: context, completion: .contentProcessed { _ in })
    }

    private func left(_ connection: NWConnection) async {
        guard let now = session, now.connection === connection else { return }
        now.stall?.cancel()
        connection.cancel()
        session = nil
        guard !isOver, accepting == nil else { return }
        // Coming back buys another guess at the code, so codes handed out are counted too.
        if handedOut >= Pairing.tries {
            // Closed by reconnects rather than wrong codes: that is what an attack looks like.
            refused("too many reconnects")
            return await finish(.tooManyTries)
        }
        if now.code != nil { tell.yield(.waiting) }
    }

    private func expire() async {
        guard accepting == nil, !isOver else { return }
        if let session { send(.result(ok: false, text: "The two minutes are up."), on: session.connection) }
        await finish(.expired)
    }

    private func finish(_ ending: Ending) async {
        guard !isOver else { return }
        isOver = true
        self.ending = ending
        timer?.cancel()
        listeners.forEach { $0.cancel() }
        // Long enough for the last message to leave.
        try? await Task.sleep(for: .milliseconds(150))
        session?.stall?.cancel()
        session?.connection.cancel()
        session = nil
        tell.yield(.ended(ending))
        tell.finish()
    }
}
