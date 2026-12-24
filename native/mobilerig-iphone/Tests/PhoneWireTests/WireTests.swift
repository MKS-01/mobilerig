import Foundation
import Testing

@testable import PhoneWire

private func packet(_ sequence: UInt16, _ timestamp: UInt8, _ payload: [UInt8], source: UInt8 = 7, last: Bool = true) -> [UInt8] {
    [0x80, (last ? 0x80 : 0) | 123, UInt8(sequence >> 8), UInt8(sequence & 0xFF), 0, 0, 0, timestamp, 0, 0, 0, source] + payload
}

@Test func onlyThePhonesPacketsAreTaken() throws {
    // Sent from loopback: heard when that is the phone's address, and not when it is another.
    let mine = try Socket(on: "::1", peer: "::1"), other = try Socket(on: "::1", peer: "fd00::1"), sender = try Socket(on: "::1", peer: "::1")
    sender.send(Data([1]), port: mine.port)
    sender.send(Data([1]), port: other.port)
    #expect(mine.receive() == [1])
    #expect(other.receive() == nil)

    #expect(Packet(packet(1, 1, [0x65, 1]), from: 7) != nil)
    #expect(Packet(packet(1, 1, [0x65, 1], source: 9), from: 7) == nil)
    #expect(Packet([0x80, 201] + [UInt8](repeating: 0, count: 10), from: 0) == nil)
}

@Test func theReportCountsOnPastTheSequencesWrap() throws {
    let answer = #"{"connection":{"streamConfig":{"SourcePort":5000,"LocalSSRC":7,"RemoteSSRC":9}}}"#
    var feedback = Feedback(try #require(Session(answer: Data(answer.utf8))))
    for sequence in [UInt16(65534), 65535, 0, 65535, 1] {
        _ = feedback.heard(try #require(Packet(packet(sequence, 1, [0x41, 1]), from: 7)))
    }
    let report = [UInt8](try #require(feedback.due(at: 0, needsKey: false).first))
    #expect(Array(report[16..<20]) == [0, 1, 0, 1])
}

@Test func onlyAPrivateTunnelAddressIsBound() {
    let mine = ["fe80::1", "2001:db8::2", "fd12:3456:789a::2"]
    #expect(Tunnel.mac(facing: "fd12:3456:789a::1", among: mine) == "fd12:3456:789a::2")
    #expect(Tunnel.mac(facing: "2001:db8::1", among: mine) == nil)
    #expect(Tunnel.mac(facing: "fe80::2", among: mine) == nil)
}

@Test func afterALostPacketNothingGoesOutUntilAKeyPicture() throws {
    var assembler = Assembler()
    func push(_ sequence: UInt16, _ timestamp: UInt8, _ payload: [UInt8]) throws -> [Picture] {
        assembler.push(try #require(Packet(packet(sequence, timestamp, payload), from: 7)))
    }
    #expect(try push(1, 1, [0x41, 1]).isEmpty)
    #expect(try push(2, 2, [0x65, 1]).first?.slices == [0, 0, 0, 1, 0x65, 1])
    #expect(try push(3, 3, [0x41, 1]).count == 1)
    #expect(try push(5, 4, [0x41, 1]).isEmpty)
    #expect(assembler.needsKey)
    #expect(try push(6, 5, [0x41, 1]).isEmpty)
    #expect(try push(7, 6, [0x65, 2]).count == 1)
    // A picture past the size limit is dropped, however many packets it comes in.
    let piece = [UInt8](repeating: 0, count: 60_000)
    for i in 0..<150 {
        #expect(assembler.push(try #require(Packet(packet(UInt16(8 + i), 7, [0x7C, i == 0 ? 0x85 : i == 149 ? 0x45 : 0x05] + piece, last: i == 149), from: 7))).isEmpty)
    }
    #expect(assembler.needsKey)
}

@Test func aCommandOutsideTheScreenOrUnknownIsRefused() {
    #expect(Command("t d 0.5 1") == .touch(.down, x: 0.5, y: 1))
    #expect(Command("c 65") == .key(usage: 4, shift: true))
    #expect(Command("t d 1.5 0") == nil)
    #expect(Command("rm -rf") == nil)
}
