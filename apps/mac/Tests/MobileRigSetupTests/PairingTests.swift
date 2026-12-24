import Foundation
import Network
import Synchronization
import Testing

@testable import MobileRigSetup

/// Both sides of pairing, against each other.
@Suite(.timeLimit(.minutes(1)))
struct PairingTests {
    private static func key(_ letter: String) -> String { "ssh-ed25519 \(String(repeating: letter, count: 68))" }
    private let mac = PairMac(name: "mac-alpha", sshKey: key("A"))!
    private let rig = PairRig(name: "rig-alpha", account: "alpha", hostKey: key("B"))!

    @Test func `only the typed code lets the Mac in, and the port closes after`() async throws {
        let door = try await Door(rig, port: 47501)
        let session = try await MacPairing.start(at: "127.0.0.1", port: 47501, as: mac)
        #expect(session.rig == rig)
        #expect(await door.next() == .asks(mac: "mac-alpha", triesLeft: 3, wasWrong: false))
        await door.pairing.type(wrong(session.code))
        #expect(await door.next() == .asks(mac: "mac-alpha", triesLeft: 2, wasWrong: true))
        #expect(door.accepted.isEmpty)
        // Return pressed again on the refused code costs nothing.
        await door.pairing.type(wrong(session.code))
        #expect(door.refused == ["mac-alpha"])
        await door.pairing.type("\(session.code.prefix(3)) \(session.code.suffix(3))")
        #expect(try await session.result().ok)
        #expect(await door.next() == .ended(.paired("mac-alpha")))
        #expect(door.accepted == [mac] && door.refused == ["mac-alpha"])
        // The port closes with it.
        await #expect(throws: MacPairing.Problem.notOpen) { try await MacPairing.start(at: "127.0.0.1", port: 47501, as: mac) }
    }

    /// Worked out from the formulas in docs/PROTOCOL.md. Both sides are this code, so only a fixed
    /// value shows that every name and key still goes into the sums.
    @Test func `the code and the commitment cover every name and key`() {
        let (macNonce, rigNonce) = (String(repeating: "1", count: 64), String(repeating: "2", count: 64))
        #expect(Pairing.commitment(mac, rig, rigNonce: rigNonce) == "a70da47a12b3ab957ce0175b0c351004c02591c911effb1a98c6890bbd1b81a0")
        #expect(Pairing.code(mac, rig, macNonce: macNonce, rigNonce: rigNonce) == "188959")
    }

    @Test func `three wrong codes close pairing and let nobody in`() async throws {
        let door = try await Door(rig, port: 47503)
        let session = try await MacPairing.start(at: "127.0.0.1", port: 47503, as: mac)
        for turn in 1...Pairing.tries {
            _ = await door.next()
            await door.pairing.type(wrong(session.code, turn))
        }
        #expect(try await session.result().ok == false)
        #expect(await door.next() == .ended(.tooManyTries))
        #expect(door.accepted.isEmpty)
    }

    @Test func `coming back for another code is limited too, and a second Mac waits its turn`() async throws {
        let door = try await Door(rig, port: 47504)
        for turn in 1...Pairing.tries {
            let session = try await MacPairing.start(at: "127.0.0.1", port: 47504, as: mac)
            #expect(await door.next() == .asks(mac: "mac-alpha", triesLeft: 3, wasWrong: false))
            if turn == 1 {
                await #expect(throws: MacPairing.Problem.notOpen) { try await MacPairing.start(at: "127.0.0.1", port: 47504, as: mac) }
            }
            session.close()
            #expect(await door.next() == (turn < Pairing.tries ? .waiting : .ended(.tooManyTries)))
        }
        // It goes into the audit log, as a refusal.
        #expect(door.accepted.isEmpty && door.refused == ["too many reconnects"])
    }

    @Test func `stopping while a Mac is being let in says paired, not stopped`() async throws {
        let door = try await Door(rig, port: 47511, takes: .milliseconds(500))
        let session = try await MacPairing.start(at: "127.0.0.1", port: 47511, as: mac)
        _ = await door.next()
        let pairing = door.pairing
        let typing = Task { await pairing.type(session.code) }
        try await Task.sleep(for: .milliseconds(100))
        #expect(door.accepted.isEmpty)
        #expect(await pairing.stop() == .paired(mac.name))
        #expect(door.accepted == [mac])
        #expect(await door.next() == .ended(.paired(mac.name)))
        await typing.value
        session.close()
    }

    @Test func `the window closes on time, also with a code on the screen`() async throws {
        let door = try await Door(rig, port: 47505, window: .seconds(1))
        let session = try await MacPairing.start(at: "127.0.0.1", port: 47505, as: mac)
        _ = await door.next()
        #expect(try await session.result().ok == false)
        #expect(await door.next() == .ended(.expired))
        await door.pairing.type(session.code)
        #expect(door.accepted.isEmpty)
    }

    @Test func `a machine in the middle swapping keys gives the two sides different codes`() async throws {
        let real = try await Door(rig, port: 47506)
        let middle = try await Door(PairRig(name: "rig-alpha", account: "alpha", hostKey: Self.key("C"))!, port: 47507)
        let victim = try await MacPairing.start(at: "127.0.0.1", port: 47507, as: mac)
        let attacker = try await MacPairing.start(at: "127.0.0.1", port: 47506, as: PairMac(name: "mac-alpha", sshKey: Self.key("C"))!)
        _ = await real.next()
        // The person types what their own Mac shows.
        await real.pairing.type(victim.code)
        #expect(await real.next() == .asks(mac: "mac-alpha", triesLeft: 2, wasWrong: true))
        #expect(real.accepted.isEmpty)
        attacker.close()
        await middle.pairing.stop()
    }

    @Test func `the Mac refuses a rig that reveals a nonce it did not commit to`() async throws {
        let liar = try await Liar(rig, port: 47508)
        await #expect(throws: MacPairing.Problem.changedAnswer) { try await MacPairing.start(at: "127.0.0.1", port: 47508, as: mac) }
        liar.stop()
    }

    @Test func `a web page, an unknown message, an oversized one and a wildcard address are refused`() async throws {
        let door = try await Door(rig, port: 47509)
        let hello = PairMessage.hello(mac).json
        #expect(await answers(port: 47509, to: hello))
        #expect(await !answers(port: 47509, to: hello, origin: "https://example.com"))
        #expect(await !answers(port: 47509, to: #"{"type":"pair.other"}"#))
        #expect(await !answers(port: 47509, to: PairMessage.nonce(Pairing.nonce()).json))
        #expect(await !answers(port: 47509, to: hello + String(repeating: " ", count: 5000)))
        await door.pairing.stop()
        #expect(await door.next() == .ended(.stopped))
        await #expect(throws: (any Error).self) { try await Door(rig, port: 47510, address: "0.0.0.0") }

        // Nothing bound for authorized_keys or the SSH config can carry an option or a second line.
        let key = Self.key("A")
        #expect(PairMac(name: "mac-alpha", sshKey: "command=\"x\" \(key)") == nil && PairMac(name: "mac-alpha", sshKey: "\(key)\n\(key)") == nil)
        #expect(PairRig(name: "rig-alpha\n  ProxyCommand x", account: "alpha", hostKey: key) == nil)
        #expect(PairRig(name: "rig-alpha", account: "alpha\n  ProxyCommand x", hostKey: key) == nil)
        #expect(PairRig(name: "rig-alpha", account: "alpha", hostKey: "\(key)\n* \(key)") == nil)

        // A field too many, another version, and text that could move a cursor.
        #expect(PairMessage(json: hello) == .hello(mac))
        #expect(PairMessage(json: hello.replacing("}", with: #","more":1}"#)) == nil)
        #expect(PairMessage(json: hello.replacing(#""v":1"#, with: #""v":2"#)) == nil)
        #expect(PairMessage(json: #"{"type":"pair.result","ok":true,"text":"\u001b[2J"}"#) == nil)
    }

    /// A code that is not this one, another for each `turn`.
    private func wrong(_ code: String, _ turn: Int = 1) -> String {
        String(format: "%06d", (Int(code)! + turn) % 1_000_000)
    }

    /// Whether the rig says anything back.
    private func answers(port: Int, to message: String, origin: String? = nil) async -> Bool {
        // The place is free again a moment after the last one left.
        try? await Task.sleep(for: .milliseconds(200))
        var request = URLRequest(url: URL(string: "wss://127.0.0.1:\(port)/v1/pair")!)
        request.setValue(origin, forHTTPHeaderField: "Origin")
        let session = URLSession(configuration: .ephemeral, delegate: Anyone(), delegateQueue: nil)
        defer { session.invalidateAndCancel() }
        let socket = session.webSocketTask(with: request)
        socket.resume()
        do {
            try await socket.send(.string(message))
            _ = try await socket.receive()
            return true
        } catch { return false }
    }
}

private final class Anyone: NSObject, URLSessionDelegate {
    func urlSession(_ session: URLSession, didReceive challenge: URLAuthenticationChallenge) async -> (URLSession.AuthChallengeDisposition, URLCredential?) {
        (.useCredential, challenge.protectionSpace.serverTrust.map(URLCredential.init(trust:)))
    }
}

/// The app's rig on loopback.
private final class Door {
    let pairing: RigPairing
    private var events: AsyncStream<RigPairing.Event>.Iterator
    private let seen: Seen
    var accepted: [PairMac] { seen.all.withLock { $0.accepted } }
    var refused: [String] { seen.all.withLock { $0.refused } }

    private final class Seen: Sendable { let all = Mutex((accepted: [PairMac](), refused: [String]())) }

    /// - Parameter takes: how long letting a Mac in takes.
    init(_ rig: PairRig, port: UInt16, address: String = "127.0.0.1", window: Duration = Pairing.window, takes: Duration = .zero) async throws {
        let seen = Seen()
        self.seen = seen
        pairing = RigPairing(rig: rig, identity: try await RigDoor.throwaway(rig.name)) { mac in
            try await Task.sleep(for: takes)
            seen.all.withLock { $0.accepted.append(mac) }
        } refused: { name in
            seen.all.withLock { $0.refused.append(name) }
        }
        events = pairing.events.makeAsyncIterator()
        try await pairing.open(on: [address], port: port, for: window)
    }

    func next() async -> RigPairing.Event? { await events.next(isolation: #isolation) }
}

/// A rig that commits to one nonce and then reveals another. The app's own rig can't be made to.
private final class Liar: Sendable {
    private let listener: NWListener

    init(_ rig: PairRig, port: UInt16) async throws {
        let identity = try await RigDoor.throwaway(rig.name)
        let tls = NWProtocolTLS.Options()
        sec_protocol_options_set_local_identity(tls.securityProtocolOptions, sec_identity_create(identity)!)
        let parameters = NWParameters(tls: tls)
        parameters.defaultProtocolStack.applicationProtocols.insert(NWProtocolWebSocket.Options(), at: 0)
        parameters.requiredLocalEndpoint = .hostPort(host: "127.0.0.1", port: .init(rawValue: port)!)
        parameters.allowLocalEndpointReuse = true
        listener = try NWListener(using: parameters)
        listener.newConnectionHandler = { connection in
            connection.start(queue: .global())
            Self.answer(connection, with: [.offer(rig, commit: String(repeating: "0", count: 64)), .reveal(String(repeating: "1", count: 64))])
        }
        let states = AsyncStream<NWListener.State> { continuation in listener.stateUpdateHandler = { continuation.yield($0) } }
        listener.start(queue: .global())
        for await state in states {
            if case .ready = state { return }
            if case .failed(let error) = state { throw error }
        }
    }

    /// One answer for each message heard.
    private static func answer(_ connection: NWConnection, with messages: [PairMessage]) {
        guard let next = messages.first else { return }
        connection.receiveMessage { _, _, _, error in
            guard error == nil else { return }
            let context = NWConnection.ContentContext(identifier: "pair", metadata: [NWProtocolWebSocket.Metadata(opcode: .text)])
            connection.send(content: Data(next.json.utf8), contentContext: context, completion: .contentProcessed { _ in })
            answer(connection, with: Array(messages.dropFirst()))
        }
    }

    func stop() { listener.cancel() }
}
