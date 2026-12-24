import Foundation

/// What the phone is told about its stream (RTCP): how much of it arrives, which keeps it sending, and when a
/// key picture is needed. RFC 3550 for the reports, RFC 4585 and RFC 5104 for the two requests.
public struct Feedback {
    /// Seconds. The phone's answer allows five between reports; a faster one lets it follow the link.
    private static let every = 1.0
    private static let askAgain = 0.3

    private let session: Session
    private var reported = -Double.infinity
    private var asked = -Double.infinity
    private var requests: UInt8 = 0

    // RFC 3550, A.1, A.3 and A.8.
    private var first: UInt32?
    private var highest: UInt32 = 0
    private var received: UInt32 = 0
    private var before: (expected: UInt32, received: UInt32) = (0, 0)
    private var transit: Double?
    private var jitter = 0.0
    private var senderReport: (middle: UInt32, at: Double)?

    public init(_ session: Session) { self.session = session }

    public mutating func heard(_ packet: Packet, at now: Double) {
        received &+= 1
        guard first != nil else {
            (first, highest) = (UInt32(packet.sequence), UInt32(packet.sequence))
            return
        }
        // The high half counts the sequence's wraps.
        let ahead = Int16(bitPattern: packet.sequence &- UInt16(truncatingIfNeeded: highest))
        if ahead > 0 { highest &+= UInt32(ahead) }
        // In the video clock's units, 90 kHz.
        let transit = (now * 90_000 - Double(packet.timestamp)).truncatingRemainder(dividingBy: 4_294_967_296)
        if let last = self.transit {
            let change = abs(transit - last)
            // More than a second is the clock's wrap, not the network.
            if change < 90_000 { jitter += (change - jitter) / 16 }
        }
        self.transit = transit
    }

    /// The phone's own report, whose time goes back to it so it can tell the round trip.
    public mutating func heard(report bytes: [UInt8], at now: Double) {
        guard bytes.count >= 28, bytes[0] >> 6 == 2, bytes[1] == 200, bytes.word(4) == session.phoneSource else { return }
        senderReport = (bytes.word(10), now)
    }

    /// What to send now, if anything.
    public mutating func due(at now: Double, needsKey: Bool) -> Data? {
        let asks = needsKey && now - asked >= Self.askAgain
        guard asks || now - reported >= Self.every else { return nil }
        reported = now
        var out = report(at: now) + name
        if asks {
            asked = now
            requests &+= 1
            // Picture Loss Indication, then Full Intra Request: which one a phone heeds is its own choice.
            out += header(1, 206, words: 2) + word(session.macSource) + word(session.phoneSource)
            out += header(4, 206, words: 4) + word(session.macSource) + word(0) + word(session.phoneSource) + word(UInt32(requests) << 24)
        }
        return out
    }

    /// The end of the stream.
    public var goodbye: Data {
        header(0, 201, words: 1) + word(session.macSource) + name + header(1, 203, words: 1) + word(session.macSource)
    }

    private mutating func report(at now: Double) -> Data {
        guard let first else { return header(0, 201, words: 1) + word(session.macSource) }
        let expected = highest &- first &+ 1
        let lost = min(max(Int64(expected) - Int64(received), -0x80_0000), 0x7F_FFFF)
        let (wanted, got) = (expected &- before.expected, received &- before.received)
        before = (expected, received)
        let fraction = wanted > got ? min(255, (UInt64(wanted - got) << 8) / UInt64(wanted)) : 0
        let since = senderReport.map { UInt32(min(max(0, now - $0.at), 60_000) * 65536) } ?? 0
        return header(1, 201, words: 7) + word(session.macSource) + word(session.phoneSource)
            + word(UInt32(fraction) << 24 | UInt32(truncatingIfNeeded: lost) & 0xFF_FFFF) + word(highest)
            + word(UInt32(jitter)) + word(senderReport?.middle ?? 0) + word(since)
    }

    /// Every compound packet names its sender: the same for all, so it says nothing about this Mac.
    private var name: Data {
        let text = Data("mobilerig".utf8)
        var chunk = word(session.macSource) + Data([1, UInt8(text.count)]) + text
        chunk.append(Data(count: 4 - chunk.count % 4))
        return header(1, 202, words: chunk.count / 4) + chunk
    }

    private func header(_ count: UInt8, _ type: UInt8, words: Int) -> Data { Data([0x80 | count, type, 0, UInt8(words)]) }
    private func word(_ value: UInt32) -> Data { withUnsafeBytes(of: value.bigEndian) { Data($0) } }
}
