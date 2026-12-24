import Foundation
import Negotiator
import Testing

@testable import PhoneWire

private let session = Session(payload: 123, macSource: 0x0A0B0C0D, phoneSource: 7, phonePort: 5000)

private func rtp(_ sequence: UInt16, _ timestamp: UInt8, _ payload: [UInt8], source: UInt8 = 7, type: UInt8 = 123, last: Bool = true) -> [UInt8] {
    [0x80, (last ? 0x80 : 0) | type, UInt8(sequence >> 8), UInt8(sequence & 0xFF), 0, 0, 0, timestamp, 0, 0, 0, source] + payload
}

/// Apple's negotiator plays both ends, so a macOS that writes its offer another way fails here.
@Test func thePhoneIsOfferedOnlyWhatThisReads() throws {
    let mac = try #require(Negotiator.make())
    let offer = try #require(Offer.narrowed(mac.offer))
    let answer = try #require(Negotiator.answer(to: offer))
    #expect(mac.accept(answer))
    #expect(mac.payload == Offer.h264 && !mac.hasLongTermReferences)
    #expect(mac.macSource != 0 && mac.phoneSource != 0)
    #expect(Offer.narrowed(Data("bplist00".utf8)) == nil)
    #expect(Offer.narrowed(mac.offer.dropLast(40)) == nil)
}

@Test func onlyThePhonesPacketsAreTaken() throws {
    #expect(Packet(rtp(1, 1, [0x41, 1]), of: session) != nil)
    #expect(Packet(rtp(1, 1, [0x41, 1], source: 8), of: session) == nil)
    #expect(Packet(rtp(1, 1, [0x41, 1], type: 100), of: session) == nil)
    // Padding and an extension that say they are longer than the packet.
    var bad = rtp(1, 1, [0x41, 200])
    bad[0] = 0xA0
    #expect(Packet(bad, of: session) == nil)
    bad[0] = 0x90
    #expect(Packet(bad, of: session) == nil)

    let phone = try Socket(on: "::1", peer: "::1"), other = try Socket(on: "::1", peer: "fd00::1")
    let sender = try Socket(on: "::1", peer: "::1")
    sender.send(Data([1]), port: phone.port)
    sender.send(Data([1]), port: other.port)
    #expect(phone.receive() == [1])
    #expect(other.receive() == nil)
}

@Test func onlyThePhonesOwnTunnelIsBound() {
    let mine = ["fe80::1", "192.168.1.2", "2001:db8::2", "fd12:3456:789a::2"]
    #expect(Tunnel.mac(facing: "fd12:3456:789a::1", among: mine) == "fd12:3456:789a::2")
    #expect(Tunnel.mac(facing: "2001:db8::1", among: mine) == nil)
    #expect(Tunnel.mac(facing: "fd99::1", among: mine) == nil)
    #expect(Tunnel.mac(facing: "fd12:3456:789a::2", among: mine) == nil)
}

@Test func aLostPacketHoldsPicturesBackUntilAKeyPicture() throws {
    var assembler = Assembler()
    func push(_ sequence: UInt16, _ timestamp: UInt8, _ payload: [UInt8], last: Bool = true, at now: Double = 0) -> [Picture] {
        assembler.push(Packet(rtp(sequence, timestamp, payload, last: last), of: session), at: now)
    }
    // SPS and PPS in one packet, then a key picture in two pieces, across the sequence's wrap.
    #expect(push(65534, 1, [0x18, 0, 2, 0x67, 1, 0, 2, 0x68, 2], last: false) == [])
    #expect(push(65535, 1, [0x7C, 0x85, 9], last: false) == [])
    let key = try #require(push(0, 1, [0x7C, 0x45, 8]).first)
    #expect(key.isKey && key.config == [0, 0, 0, 1, 0x67, 1, 0, 0, 0, 1, 0x68, 2] && key.slices == [0, 0, 0, 1, 0x65, 9, 8])

    // Out of order is put right, with nothing asked for.
    #expect(push(2, 3, [0x41, 3]) == [])
    #expect(push(1, 2, [0x41, 2]).map(\.timestamp) == [2, 3])
    #expect(!assembler.needsKey)

    // One that never comes, with a still screen after it.
    #expect(push(4, 5, [0x41, 5], at: 1) == [])
    let nothing = assembler.push(nil, at: 1.1)
    #expect(nothing == [] && assembler.needsKey)
    #expect(push(5, 6, [0x41, 6], at: 1.2) == [])
    #expect(push(6, 7, [0x65, 7], at: 1.3).map(\.isKey) == [true])
    #expect(push(7, 8, [0x41, 8], at: 1.4).count == 1 && !assembler.needsKey)

    // One that never ends is dropped at the limit.
    var sequence: UInt16 = 8
    let piece = [UInt8](repeating: 1, count: 60_000)
    #expect(push(sequence, 9, [0x7C, 0x85] + piece, last: false) == [])
    for _ in 0...(Assembler.largest / piece.count) {
        sequence += 1
        #expect(push(sequence, 9, [0x7C, 0x05] + piece, last: false) == [])
    }
    #expect(push(sequence + 1, 9, [0x7C, 0x45, 1]) == [] && assembler.needsKey)

    var bare = Assembler()
    let key2 = bare.push(Packet(rtp(1, 1, [0x65, 1]), of: session), at: 0)
    #expect(key2.first?.config == nil && bare.hasUnreadableKey)
}

/// As an iPhone 13 mini on iOS 27.3.1 sends them, but for the sets' own bytes.
@Test func theParameterSetsComeInApplesOwnUnit() {
    let sets: [UInt8] = [1, 0x64, 0, 0x33, 0xFF, 0xE1, 0, 2, 0x27, 1, 1, 0, 2, 0x28, 2]
    let avcC = [0, 0, 0, UInt8(8 + sets.count)] + Array("avcC".utf8) + sets
    let good = [0x92, 0xE6, 0xC0, 0xA3, 0, 0, 0, UInt8(86 + avcC.count)] + Array("avc1".utf8) + [UInt8](repeating: 0, count: 78) + avcC
    func config(_ unit: [UInt8]) -> [UInt8]? {
        var assembler = Assembler()
        _ = assembler.push(Packet(rtp(1, 1, unit, last: false), of: session), at: 0)
        return assembler.push(Packet(rtp(2, 1, [0x65, 1]), of: session), at: 0).first?.config
    }
    #expect(config(good) == [0, 0, 0, 1, 0x27, 1, 0, 0, 0, 1, 0x28, 2])
    // Cut short anywhere, or a length that points past the end: not read, and no crash.
    for end in 1..<good.count { #expect(config(Array(good[..<end])) == nil) }
    for at in [7, 93, 105, 110] {
        var bad = good
        bad[at] = 0xFF
        #expect(config(bad) == nil)
    }
}

@Test func theReportCountsLossesPastTheSequencesWrap() throws {
    var feedback = Feedback(session)
    func due(_ now: Double, needsKey: Bool = false) -> [UInt8]? { feedback.due(at: now, needsKey: needsKey).map { [UInt8]($0) } }
    #expect(due(0)?.count == 8 + 20)
    for sequence: UInt16 in [65534, 65535, 1, 2] { feedback.heard(try #require(Packet(rtp(sequence, 1, [0x41]), of: session)), at: 0.5) }
    #expect(due(0.6) == nil)
    let report = try #require(due(1))
    // One of five lost: 51/256, 1 in all, highest 2 after one wrap.
    #expect(report[1] == 201 && Array(report[8..<20]) == [0, 0, 0, 7, 51, 0, 0, 1, 0, 1, 0, 2])
    // A key picture is asked for at once, then no faster than the phone can answer.
    let asked = try #require(due(1.1, needsKey: true))
    #expect(asked.count == 32 + 20 + 12 + 20 && Array(asked[52...53]) == [0x81, 206] && Array(asked[64...65]) == [0x84, 206])
    #expect(due(1.2, needsKey: true) == nil)
}

@Test func aCommandOutsideTheScreenOrUnknownIsRefused() {
    #expect(Command("t d 0.5 1") == .touch(.down, x: 0.5, y: 1))
    for line in ["t d 0.5 1.1", "t d nan 0", "t x 0 0", "n Power", "c 233", "c 10", "q", ""] { #expect(Command(line) == nil) }
    let keys: [(Character, Int, Bool)] = [("a", 4, false), ("Z", 29, true), ("0", 39, false), (")", 39, true), (" ", 44, false), ("\\", 49, false), ("?", 56, true)]
    for (character, usage, shift) in keys {
        #expect(Command("c \(character.unicodeScalars.first!.value)") == .key(usage: usage, shift: shift))
    }
    #expect(Command("n ArrowUp") == .key(usage: 82, shift: false))
    func button(_ usage: Int, _ isDown: Bool) -> Step { .button(page: 7, usage: usage, isDown: isDown) }
    #expect(Command("c 90")?.steps == [button(0xE1, true), button(29, true), button(29, false), button(0xE1, false), .settle])
    #expect(Command("s")?.steps.filter { $0 == .button(page: 12, usage: 0x40, isDown: true) }.count == 2)
}
