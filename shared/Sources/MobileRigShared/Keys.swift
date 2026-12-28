import CryptoKit
import Foundation
@preconcurrency import Security // SecIdentity and SecCertificate are immutable, but not marked so

/// The keys and certificates pairing wrote, all PEM, and the check of who is at the other end of a connection.
public enum Keys {
    public static func der(pem: String) -> Data? {
        Data(base64Encoded: pem.split(whereSeparator: \.isNewline).filter { !$0.hasPrefix("-----") }.joined())
    }

    public static func certificate(pem: String) -> SecCertificate? {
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

    /// In this process's memory only: nothing is added to a keychain.
    public static func identity(key: String, certificate: String) -> SecIdentity? {
        guard let certificate = Self.certificate(pem: certificate), let key = privateKey(pem: key),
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

    /// The very certificate pinned at pairing, and still valid: public certificate authorities have no say. That says exactly
    /// who it is, so the address is not checked against the names in it: a rig may be on a new one.
    public static func isPinned(_ trust: SecTrust, to pinned: [SecCertificate]) -> Bool {
        guard let leaf = (SecTrustCopyCertificateChain(trust) as? [SecCertificate])?.first,
            let match = pinned.first(where: { SecCertificateCopyData($0) as Data == SecCertificateCopyData(leaf) as Data })
        else { return false }
        SecTrustSetPolicies(trust, SecPolicyCreateBasicX509())
        SecTrustSetAnchorCertificates(trust, [match] as CFArray)
        SecTrustSetAnchorCertificatesOnly(trust, true)
        return SecTrustEvaluateWithError(trust, nil)
    }
}
