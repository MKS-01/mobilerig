import Foundation

/// UDP on this Mac's end of the tunnel only, and only the phone at the other end is heard.
public final class Socket {
    private let descriptor: Int32
    private let peer: [UInt8]
    public let port: UInt16

    public struct Failure: Error {}

    public init(on mac: String, peer: String) throws {
        let descriptor = socket(AF_INET6, SOCK_DGRAM, 0)
        self.descriptor = descriptor
        guard descriptor >= 0, let far = Tunnel.bytes(peer), var local = Self.address(mac, port: 0) else {
            throw Failure()
        }
        self.peer = far
        var room: Int32 = 4 * 1024 * 1024
        setsockopt(descriptor, SOL_SOCKET, SO_RCVBUF, &room, socklen_t(MemoryLayout<Int32>.size))
        // So the sender's reports go out also while no packet comes.
        var wait = timeval(tv_sec: 0, tv_usec: 100_000)
        setsockopt(descriptor, SOL_SOCKET, SO_RCVTIMEO, &wait, socklen_t(MemoryLayout<timeval>.size))
        var length = socklen_t(MemoryLayout<sockaddr_in6>.size)
        let bound = withUnsafeMutablePointer(to: &local) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                bind(descriptor, $0, length) == 0 && getsockname(descriptor, $0, &length) == 0
            }
        }
        guard bound else { throw Failure() }
        port = UInt16(bigEndian: local.sin6_port)
    }

    /// The next datagram from the phone, or nil after a tenth of a second.
    public func receive() -> [UInt8]? {
        var from = sockaddr_in6()
        var length = socklen_t(MemoryLayout<sockaddr_in6>.size)
        var buffer = [UInt8](repeating: 0, count: 65536)
        let n = withUnsafeMutablePointer(to: &from) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                recvfrom(descriptor, &buffer, buffer.count, 0, $0, &length)
            }
        }
        guard n > 0, withUnsafeBytes(of: from.sin6_addr, { Array($0) }) == peer else { return nil }
        return Array(buffer[0..<n])
    }

    public func send(_ data: Data, port: UInt16) {
        var raw = in6_addr()
        withUnsafeMutableBytes(of: &raw) { $0.copyBytes(from: peer) }
        var to = sockaddr_in6()
        to.sin6_len = UInt8(MemoryLayout<sockaddr_in6>.size)
        to.sin6_family = sa_family_t(AF_INET6)
        to.sin6_port = port.bigEndian
        to.sin6_addr = raw
        _ = data.withUnsafeBytes { bytes in
            withUnsafePointer(to: &to) {
                $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                    sendto(descriptor, bytes.baseAddress, bytes.count, 0, $0, socklen_t(MemoryLayout<sockaddr_in6>.size))
                }
            }
        }
    }

    private static func address(_ text: String, port: UInt16) -> sockaddr_in6? {
        var address = sockaddr_in6()
        address.sin6_len = UInt8(MemoryLayout<sockaddr_in6>.size)
        address.sin6_family = sa_family_t(AF_INET6)
        address.sin6_port = port.bigEndian
        guard inet_pton(AF_INET6, text, &address.sin6_addr) == 1 else { return nil }
        return address
    }

    /// This Mac's IPv6 addresses.
    public static func addresses() -> [String] {
        var first: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&first) == 0 else { return [] }
        defer { freeifaddrs(first) }
        return sequence(first: first) { $0?.pointee.ifa_next }.compactMap { entry in
            guard let address = entry?.pointee.ifa_addr, address.pointee.sa_family == sa_family_t(AF_INET6) else { return nil }
            var name = [CChar](repeating: 0, count: Int(NI_MAXHOST))
            guard getnameinfo(address, socklen_t(address.pointee.sa_len), &name, socklen_t(name.count), nil, 0, NI_NUMERICHOST) == 0
            else { return nil }
            return String(decoding: name.prefix { $0 != 0 }.map { UInt8(bitPattern: $0) }, as: UTF8.self)
        }
    }
}
