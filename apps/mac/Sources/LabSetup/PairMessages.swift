import CryptoKit
import Foundation

/// Pairing by a typed code. The messages, limits and sums are those of packages/protocol/src/pairing.ts
/// and packages/security/src/pairing.ts, and docs/PROTOCOL.md says why they come in this order.
public enum Pairing {
    /// The pairing listener's own port, never mmld's.
    public static let port: UInt16 = 7413
    static let version = 1
    /// An RSA-4096 public key is the biggest part of a message.
    static let maxBytes = 4096
    public static let window = Duration.seconds(120)
    /// Wrong codes typed, and separately codes handed out, before pairing closes.
    public static let tries = 3

    static func nonce() -> String {
        SymmetricKey(size: .bits256).withUnsafeBytes { $0.map { String(format: "%02x", $0) }.joined() }
    }

    /// The 6 digits. They change if any key, name or nonce differs between the two Macs.
    static func code(_ mac: PairMac, _ rig: PairRig, macNonce: String, rigNonce: String) -> String {
        let digest = sha256("mml-pair-code-1", terms(mac, rig), macNonce, rigNonce)
        let number = digest.prefix(6).reduce(UInt64(0)) { $0 << 8 | UInt64($1) }
        return String(format: "%06llu", number % 1_000_000)
    }

    /// What the rig sends before it has seen the Mac's nonce, so it can't pick its own to fit.
    static func commitment(_ mac: PairMac, _ rig: PairRig, rigNonce: String) -> String {
        hex(sha256("mml-pair-commit-1", terms(mac, rig), rigNonce))
    }

    static func same(_ a: String, _ b: String) -> Bool {
        let (a, b) = (Array(a.utf8), Array(b.utf8))
        return a.count == b.count && zip(a, b).reduce(0) { $0 | ($1.0 ^ $1.1) } == 0
    }

    private static func terms(_ mac: PairMac, _ rig: PairRig) -> String {
        hex(sha256("mml-pair-terms-1", mac.name, mac.sshKey, rig.name, rig.account, rig.hostKey))
    }

    /// A JSON array keeps the parts apart. Every part is checked before it gets here, and none of them
    /// may hold a character that JSON escapes.
    private static func sha256(_ parts: String...) -> SHA256.Digest {
        SHA256.hash(data: Data("[\(parts.map { "\"\($0)\"" }.joined(separator: ","))]".utf8))
    }

    private static func hex(_ digest: SHA256.Digest) -> String { digest.map { String(format: "%02x", $0) }.joined() }

    // MARK: What each field may be

    public static func isCallsign(_ text: String) -> Bool { text.wholeMatch(of: /[a-z][a-z0-9\-]{0,31}/) != nil }

    static func isAccount(_ text: String) -> Bool { text.wholeMatch(of: /[A-Za-z0-9_][A-Za-z0-9._\-]{0,31}/) != nil }

    /// "type base64", without the comment: that is often a name or an email.
    static func isSSHKey(_ text: String) -> Bool {
        text.wholeMatch(of: /(ssh-ed25519|ecdsa-sha2-nistp256|ssh-rsa) [A-Za-z0-9+\/]{40,1000}={0,2}/) != nil
    }

    static func isHex32(_ text: String) -> Bool { text.wholeMatch(of: /[0-9a-f]{64}/) != nil }
}

/// The Mac that asks: its name, and the SSH key it wants let in.
public struct PairMac: Sendable, Equatable {
    public let name: String
    public let sshKey: String

    public init?(name: String, sshKey: String) {
        guard Pairing.isCallsign(name), Pairing.isSSHKey(sshKey) else { return nil }
        (self.name, self.sshKey) = (name, sshKey)
    }
}

/// The rig that answers: its name, the account SSH logs in as, and its SSH host key.
public struct PairRig: Sendable, Equatable {
    public let name: String
    public let account: String
    public let hostKey: String

    public init?(name: String, account: String, hostKey: String) {
        guard Pairing.isCallsign(name), Pairing.isAccount(account), Pairing.isSSHKey(hostKey) else { return nil }
        (self.name, self.account, self.hostKey) = (name, account, hostKey)
    }
}

enum PairMessage: Equatable {
    /// Mac to rig, first.
    case hello(PairMac)
    /// Rig to Mac.
    case offer(PairRig, commit: String)
    /// Mac to rig, once it holds the rig's commitment.
    case nonce(String)
    /// Rig to Mac: the nonce it committed to.
    case reveal(String)
    /// Rig to Mac: how it ended. Only a label, since the person confirms on the Mac too.
    case result(ok: Bool, text: String)

    /// Nil for anything else: too long, an unknown type, a field too many or one out of shape.
    init?(json: String) {
        let data = Data(json.utf8)
        guard data.count <= Pairing.maxBytes, let wire = try? JSONDecoder().decode(Wire.self, from: data),
            let fields = try? JSONDecoder().decode(Fields.self, from: data).names
        else { return nil }
        func has(_ names: String...) -> Bool { fields == Set(names + ["type"]) }
        switch wire.type {
        case "pair.hello" where has("v", "name", "sshKey") && wire.v == Pairing.version:
            guard let mac = PairMac(name: wire.name ?? "", sshKey: wire.sshKey ?? "") else { return nil }
            self = .hello(mac)
        case "pair.offer" where has("v", "rig", "account", "hostKey", "commit") && wire.v == Pairing.version:
            guard let rig = PairRig(name: wire.rig ?? "", account: wire.account ?? "", hostKey: wire.hostKey ?? ""),
                let commit = wire.commit, Pairing.isHex32(commit)
            else { return nil }
            self = .offer(rig, commit: commit)
        case "pair.nonce" where has("nonce"), "pair.reveal" where has("nonce"):
            guard let nonce = wire.nonce, Pairing.isHex32(nonce) else { return nil }
            self = wire.type == "pair.nonce" ? .nonce(nonce) : .reveal(nonce)
        case "pair.result" where has("ok", "text"):
            // Printable only: it is shown before anyone has vouched for the sender.
            guard let ok = wire.ok, let text = wire.text, text.wholeMatch(of: /[ -~]{0,200}/) != nil else { return nil }
            self = .result(ok: ok, text: text)
        default: return nil
        }
    }

    var json: String {
        var wire: Wire
        switch self {
        case .hello(let mac):
            wire = Wire(type: "pair.hello", v: Pairing.version, name: mac.name, sshKey: mac.sshKey)
        case .offer(let rig, let commit):
            wire = Wire(type: "pair.offer", v: Pairing.version, rig: rig.name, account: rig.account)
            (wire.hostKey, wire.commit) = (rig.hostKey, commit)
        case .nonce(let nonce): wire = Wire(type: "pair.nonce", nonce: nonce)
        case .reveal(let nonce): wire = Wire(type: "pair.reveal", nonce: nonce)
        case .result(let ok, let text): wire = Wire(type: "pair.result", ok: ok, text: text)
        }
        // Strings, numbers and a flag always encode.
        return String(decoding: try! JSONEncoder().encode(wire), as: UTF8.self)
    }

    private struct Wire: Codable {
        let type: String
        var v: Int?
        var name, sshKey, rig, account, hostKey, commit, nonce: String?
        var ok: Bool?
        var text: String?
    }

    /// The names of every field that is there, also the ones nobody knows.
    private struct Fields: Decodable {
        struct Key: CodingKey {
            let stringValue: String
            var intValue: Int? { nil }
            init?(stringValue: String) { self.stringValue = stringValue }
            init?(intValue: Int) { nil }
        }
        let names: Set<String>
        init(from decoder: any Decoder) throws {
            names = Set(try decoder.container(keyedBy: Key.self).allKeys.map(\.stringValue))
        }
    }
}
