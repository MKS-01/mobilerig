// The rig over Wi-Fi: off until it is switched on at the rig, on one private address of the Wi-Fi card, with the
// same pinned keys as the cable. Pairing never happens here.
import Foundation
import SystemConfiguration

/// Wi-Fi cards only: never Ethernet, a VPN or a shared connection.
func wifiInterfaces() -> Set<String> {
    let all = SCNetworkInterfaceCopyAll() as? [SCNetworkInterface] ?? []
    return Set(all.filter { SCNetworkInterfaceGetInterfaceType($0) == kSCNetworkInterfaceTypeIEEE80211 }
        .compactMap { SCNetworkInterfaceGetBSDName($0) as String? })
}

/// The one address wireless may listen on, or nil: IPv4, on Wi-Fi, from a private range.
public func wirelessAddress() -> String? { wirelessAddress(in: localAddresses(), wifi: wifiInterfaces()) }

func wirelessAddress(in addresses: [(interface: String, address: String)], wifi: Set<String>) -> String? {
    addresses.first { wifi.contains($0.interface) && isPrivate($0.address) }?.address
}

private func isPrivate(_ address: String) -> Bool {
    var raw = in_addr()
    guard inet_pton(AF_INET, address, &raw) == 1 else { return false }
    let ip = UInt32(bigEndian: raw.s_addr)
    return ip >> 24 == 10 || ip >> 20 == 0xAC1 || ip >> 16 == 0xC0A8
}

/// The name macOS itself answers to on a local network. It outlives a change of address.
public func wirelessName() -> String? { (SCDynamicStoreCopyLocalHostName(nil) as String?).map { "\($0).local" } }

/// How a device's picture is made, as the links to it need.
public struct Tuning: Equatable, Sendable {
    var bitrate = Pace.most
    /// No new picture until this is lifted, and then the newest one. Skipping before the encoder breaks nothing;
    /// a picture dropped after it costs a key frame.
    var isHeld = false
    /// Off, key frames come only when asked for: each is a burst, and a connection that loses nothing needs none.
    var hasRegularKeys = true
}

/// How much a wireless link takes. The Mac answers each picture; when every answer of a while is late, pictures
/// wait somewhere on the way, and the next ones are made smaller. One late answer is only Wi-Fi.
final class Pace: @unchecked Sendable {
    static let most = 8_000_000, least = 1_000_000
    /// Longer than the quickest answer by this much is a queue, not the link's own delay.
    private static let late = 0.04
    /// This many on the way, and the next picture is not made yet.
    static let full = 3
    /// This much, and pictures are skipped until the link has caught up. Only for a device more than one Mac watches.
    private static let tooLate = 0.12

    private let clock: () -> Double
    private let lock = NSLock()
    private var waiting: [Double] = []
    private var quickest = Double.infinity, quickestLately = Double.infinity
    private var lookedAt = 0.0, changedAt = 0.0
    private var bits = Pace.most

    init(clock: @escaping () -> Double = { ProcessInfo.processInfo.systemUptime }) { self.clock = clock }

    /// Bits a second.
    var rate: Int { lock.withLock { bits } }

    var isLate: Bool {
        lock.withLock {
            guard waiting.count >= 3, let first = waiting.first else { return false }
            return clock() - first > (quickest.isFinite ? quickest : 0.3) + Self.tooLate
        }
    }

    var isFull: Bool { lock.withLock { waiting.count >= Self.full } }

    func sent() { lock.withLock { waiting.append(clock()) } }

    func answered() {
        lock.withLock {
            guard !waiting.isEmpty else { return }
            let now = clock(), took = now - waiting.removeFirst()
            quickest = min(quickest, took)
            quickestLately = min(quickestLately, took)
            guard now - lookedAt >= 0.15 else { return }
            if quickestLately <= quickest + Self.late {
                if now - changedAt >= 1 { change(to: bits / 4 * 5, now) }
            } else if bits > Self.least {
                change(to: bits / 10 * 7, now)
            } else {
                quickest = quickestLately  // Nothing left to lower: the link itself is slower now.
            }
            (lookedAt, quickestLately) = (now, .infinity)
        }
    }

    private func change(to rate: Int, _ now: Double) { (bits, changedAt) = (min(max(rate, Self.least), Self.most), now) }
}
