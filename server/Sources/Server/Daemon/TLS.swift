// Mutual TLS 1.3, pinned: this rig's key on one side and only the paired Macs' certificates on the
// other. Nothing is added to a keychain.
import CryptoKit
import Foundation
import MobileRigShared
import Network
@preconcurrency import Security

/// One rig serves two Macs: a starting point, not a design limit; mobilerigd takes --max-macs.
public let defaultMaxMacs = 2

extension Keys {
    /// SHA-256 of the certificate, as colon-separated hex.
    static func fingerprint(pem: String) -> String {
        SHA256.hash(data: der(pem: pem) ?? Data()).map { String(format: "%02X", $0) }.joined(separator: ":")
    }
}

/// This rig's identity and the Macs it trusts.
public struct Trust: Sendable {
    public enum Problem: LocalizedError {
        case noPeers, badIdentity, badPeer
        public var errorDescription: String? {
            switch self {
            case .noPeers: "no pinned peers; refusing to start an open server"
            case .badIdentity: "this rig's identity can't be read"
            case .badPeer: "a pinned certificate can't be read"
            }
        }
    }

    public let certificate: String
    public let peers: [String]
    private let identity: SecIdentity
    private let pinned: [SecCertificate]

    public init(key: String, certificate: String, peers: [String]) throws {
        guard !peers.isEmpty else { throw Problem.noPeers }
        guard let identity = Keys.identity(key: key, certificate: certificate) else { throw Problem.badIdentity }
        pinned = try peers.map { pem in
            guard let certificate = Keys.certificate(pem: pem) else { throw Problem.badPeer }
            return certificate
        }
        (self.identity, self.certificate, self.peers) = (identity, certificate, peers)
    }

    /// A queue of its own: busy work elsewhere must not stop new handshakes.
    private static let checking = DispatchQueue(label: "mobilerig.verify", qos: .userInitiated)

    func options() -> NWProtocolTLS.Options {
        let options = NWProtocolTLS.Options()
        let security = options.securityProtocolOptions
        sec_protocol_options_set_min_tls_protocol_version(security, .TLSv13)
        sec_protocol_options_set_local_identity(security, sec_identity_create(identity)!)
        sec_protocol_options_set_peer_authentication_required(security, true)
        // No resumption: every connection shows its certificate again.
        sec_protocol_options_set_tls_tickets_enabled(security, false)
        let pinned = self.pinned
        sec_protocol_options_set_verify_block(
            security,
            { _, peer, answer in
                let trust = sec_trust_copy_ref(peer).takeRetainedValue()
                answer(Keys.isPinned(trust, to: pinned))
            }, Trust.checking)
        return options
    }
}
