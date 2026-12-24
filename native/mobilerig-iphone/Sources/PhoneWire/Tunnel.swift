import Foundation

/// Apple's CoreDevice tunnel: a private IPv6 network (fd00::/8) of this Mac and the phone alone.
public enum Tunnel {
    /// This Mac's address on the phone's own tunnel. Nil rather than any other address.
    public static func mac(facing phone: String, among addresses: [String]) -> String? {
        guard let far = bytes(phone), far[0] == 0xFD else { return nil }
        return addresses.first { address in
            guard let near = bytes(address) else { return false }
            return near != far && near.prefix(8) == far.prefix(8)
        }
    }

    /// An IPv6 address's 16 bytes. One with a zone (`%en0`) is refused.
    static func bytes(_ address: String) -> [UInt8]? {
        var raw = in6_addr()
        guard inet_pton(AF_INET6, address, &raw) == 1 else { return nil }
        return withUnsafeBytes(of: raw) { Array($0) }
    }
}
