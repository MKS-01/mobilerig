// Mutual TLS 1.3, pinned: this rig's key on one side and only the paired Macs' certificates on the
// other. Nothing is added to a keychain.
import CryptoKit
import Foundation
import Network
@preconcurrency import Security

/// One rig serves two Macs: a starting point, not a design limit; mobilerigd takes --max-macs.
public let defaultMaxMacs = 2

public enum Keys {
    static func der(pem: String) -> Data? {
        Data(base64Encoded: pem.split(whereSeparator: \.isNewline).filter { !$0.hasPrefix("-----") }.joined())
    }

    static func certificate(pem: String) -> SecCertificate? {
        der(pem: pem).flatMap { SecCertificateCreateWithData(nil, $0 as CFData) }
    }

    /// The openssl in macOS drops a key's leading zero bytes, about one key in 256, and CryptoKit
    /// takes only all 32. Such a key is fine once the zeros are back.
    static func privateKey(pem: String) -> P256.Signing.PrivateKey? {
        if let key = try? P256.Signing.PrivateKey(pemRepresentation: pem) { return key }
        // SEC 1: a sequence (0x30, its length), version 1 (02 01 01), then the key (04, its length).
        guard let der = der(pem: pem).map(Array.init), der.count > 7, der[0] == 0x30, der[1] < 0x80,
            der[2...5].elementsEqual([2, 1, 1, 4]), case let count = Int(der[6]), (1..<32).contains(count),
            der.count >= 7 + count
        else { return nil }
        return try? P256.Signing.PrivateKey(rawRepresentation: Data(count: 32 - count) + der[7..<7 + count])
    }

    static func identity(key: String, certificate pem: String) -> SecIdentity? {
        guard let certificate = certificate(pem: pem), let key = privateKey(pem: key),
            let secKey = SecKeyCreateWithData(
                key.x963Representation as CFData,
                [kSecAttrKeyType: kSecAttrKeyTypeECSECPrimeRandom, kSecAttrKeyClass: kSecAttrKeyClassPrivate] as CFDictionary,
                nil)
        else { return nil }
        return SecIdentityCreate(nil, certificate, secKey)
    }

    /// SHA-256 of the certificate, as colon-separated hex.
    public static func fingerprint(pem: String) -> String {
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
                answer(Trust.accepts(trust, pinned: pinned))
            }, Trust.checking)
        return options
    }

    /// The very certificate pinned at pairing, and still valid. Public certificate authorities have no say.
    private static func accepts(_ trust: SecTrust, pinned: [SecCertificate]) -> Bool {
        guard let leaf = (SecTrustCopyCertificateChain(trust) as? [SecCertificate])?.first,
            let match = pinned.first(where: { SecCertificateCopyData($0) as Data == SecCertificateCopyData(leaf) as Data })
        else { return false }
        SecTrustSetPolicies(trust, SecPolicyCreateBasicX509())
        SecTrustSetAnchorCertificates(trust, [match] as CFArray)
        SecTrustSetAnchorCertificatesOnly(trust, true)
        return SecTrustEvaluateWithError(trust, nil)
    }
}
