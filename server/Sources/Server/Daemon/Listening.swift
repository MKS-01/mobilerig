// Where mobilerigd may listen, and the addresses that come and go: the cable and Wi-Fi.

import Darwin
import Foundation

// MARK: Where it may listen

/// Each address of this Mac and the interface it is on.
func localAddresses() -> [(interface: String, address: String)] {
    var first: UnsafeMutablePointer<ifaddrs>?
    guard getifaddrs(&first) == 0 else { return [] }
    defer { freeifaddrs(first) }
    var out: [(String, String)] = []
    var next = first
    while let entry = next?.pointee {
        next = entry.ifa_next
        guard let address = entry.ifa_addr, [AF_INET, AF_INET6].contains(Int32(address.pointee.sa_family)) else { continue }
        var host = [CChar](repeating: 0, count: Int(NI_MAXHOST))
        guard getnameinfo(address, socklen_t(address.pointee.sa_len), &host, socklen_t(host.count), nil, 0, NI_NUMERICHOST) == 0
        else { continue }
        out.append((String(cString: entry.ifa_name), String(cString: host)))
    }
    return out
}

public struct BindError: LocalizedError {
    let why: String
    /// The address may still come: Thunderbolt has none while the cable is out.
    var isMissing = false
    public var errorDescription: String? { why }
}

/// Only one concrete address of Thunderbolt (a bridge, bridgeN) or loopback: never Wi-Fi, Ethernet or
/// every interface. Network addresses stay out of messages and logs; only the interface is named.
func checkBind(_ bind: String, addresses: [(interface: String, address: String)] = localAddresses()) throws {
    if ["0.0.0.0", "::", "::0", "0:0:0:0:0:0:0:0"].contains(bind) {
        throw BindError(why: "refusing to listen on every interface (\(bind))")
    }
    var four = in_addr(), six = in6_addr()
    guard inet_pton(AF_INET, bind, &four) == 1 || inet_pton(AF_INET6, bind, &six) == 1 else {
        throw BindError(why: "bind must be an IP address")
    }
    guard let owner = addresses.first(where: { $0.address == bind })?.interface else {
        throw BindError(why: "the bind address is not an address of this Mac", isMissing: true)
    }
    guard owner == "lo0" || owner.hasPrefix("bridge") else { throw BindError(why: "the bind address is on \(owner), not Thunderbolt") }
}

extension Daemon {
    /// The same check as at the start: an address that turns up on anything but Thunderbolt is not used.
    func followCable() {
        for bind in missing where (try? checkBind(bind)) != nil {
            guard let listener = try? Listener(host: bind, port: o.port, trust: o.trust, serve: { [weak self] in self?.serve($0) }) else { continue }
            lock.withLock { listeners.append(listener) }
            missing.removeAll { $0 == bind }
        }
    }

    /// On, off, or on another address since the last look. Only this timer's queue calls it.
    func followWireless() {
        let host = !o.isLocal && o.wireless() ? o.wirelessAddress() : nil
        let now = lock.withLock { radio }
        guard host != now?.host || now?.listener.isBroken == true else { return }
        lock.withLock { radio = nil }
        now?.listener.stop()
        guard let host else { return }
        do {
            let listener = try Listener(host: host, port: o.port, trust: o.trust, isWireless: true) { [weak self] in self?.serve($0) }
            lock.withLock { radio = (host, listener) }
        } catch {
            // Tried again in 2 seconds. The address stays out of the log.
            FileHandle.standardError.write(Data("mobilerigd: could not listen on Wi-Fi\n".utf8))
        }
    }
}
