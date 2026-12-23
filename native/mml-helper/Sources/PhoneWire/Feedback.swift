// The RTCP that Device Hub sends back, and when. Adapted from tddworks/baguette (Apache-2.0, see NOTICE).
import Foundation

public struct Feedback {
    let reporter: UInt32
    let source: UInt32

    private var highest: UInt32 = 0
    private var first: UInt16?
    private var last: UInt16 = 0
    private var pictures: UInt16 = 0
    private var reported = -Double.infinity
    private var steered = -Double.infinity
    private var asked = -Double.infinity

    public init(_ session: Session) {
        (reporter, source) = (session.ourSource, session.phoneSource)
    }

    /// The acknowledgement of a picture's last packet, if this was one.
    public mutating func heard(_ packet: Packet) -> Data? {
        // Counted on past 65535; a late packet does not count back.
        if first == nil {
            first = packet.sequence
            highest = UInt32(packet.sequence)
        } else {
            let step = Int16(bitPattern: packet.sequence &- UInt16(truncatingIfNeeded: highest))
            if step > 0 { highest &+= UInt32(step) }
        }
        last = packet.sequence
        guard packet.marker else { return nil }
        pictures &+= 1
        return Self.words([0x80CC_0003, reporter, 0x0000_0005, packet.timestamp])
    }

    /// What is due `now` seconds in. The phone stops after about 20 s without a report.
    public mutating func due(at now: Double, needsKey: Bool) -> [Data] {
        var out: [Data] = []
        if now - reported >= 1 {
            out.append(Self.words([0x81C9_0007, reporter, source, 0, highest, 0, 0, 0]))
            reported = now
        }
        // The phone's encoder steers by this one; without it fast motion smears.
        if let first, now - steered >= 0.049 {
            let clock = UInt32(truncatingIfNeeded: Int(now * 1000)) & 0xFFFF
            out.append(Self.words([
                0x80CC_0007, reporter, 0x5243_544C, 0x8500_0004,
                UInt32(pictures) << 16, 0, clock << 16, UInt32(last &- first) << 16,
            ]))
            steered = now
        }
        // Asked again: a request can be lost too.
        if needsKey, now - asked >= 0.3 {
            out.append(Self.words([0x81CE_0002, reporter, source]))
            asked = now
        }
        return out
    }

    public var goodbye: Data { Self.words([0x81CB_0001, reporter]) }

    private static func words(_ words: [UInt32]) -> Data {
        words.map(\.bigEndian).withUnsafeBytes { Data($0) }
    }
}
