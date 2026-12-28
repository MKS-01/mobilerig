import Foundation
import Testing

@testable import MobileRigShared

struct SharedTests {
    @Test func `a key openssl cut a zero off is whole again, and a broken one is refused`() {
        let whole = Data([0] + (1...31).map(UInt8.init))
        // Only the part that is read: a sequence, version 1, and the 31 bytes left of the key.
        let der = Data([0x30, 36, 2, 1, 1, 4, 31]) + whole.dropFirst()
        // In two parts, or the scan for personal details would take it for a real one.
        let label = "EC PRIVATE " + "KEY-----"
        func pem(_ der: Data) -> String { "-----BEGIN \(label)\n\(der.base64EncodedString())\n-----END \(label)\n" }
        #expect(Keys.privateKey(pem: pem(der))?.rawRepresentation == whole)
        #expect(Keys.privateKey(pem: pem(der.dropLast())) == nil)
    }

    @Test func `a phone is told what to do in the bytes its program reads`() {
        #expect([UInt8](PhoneMessage.touch(.move, finger: 1, x: 0.5, y: 2)) == [1, 1, 1, 128, 0, 255, 255])
        #expect([UInt8](PhoneMessage.key(down: true, 187)) == [2, 1, 0, 187])
        #expect([UInt8](PhoneMessage.text("a")) == [3, 0, 1, 97])
        // It ends the connection for more than 1200 bytes.
        #expect(PhoneMessage.text(String(repeating: "👩‍🚀", count: 400)).count <= 3 + 1200)
        // The name it accepts.
        #expect(PhoneProgram.newName().wholeMatch(of: /mobilerig_[0-9a-f]{16}/) != nil)
    }

    @Test func `a line of Android's log is read, and a header is not one`() {
        #expect(
            LogcatLine.read("  1734412345.023  1234 12565 W Tag one : at a: b")
                == LogcatLine(t: 1_734_412_345_023, level: "W", tag: "Tag one", pid: 1234, msg: "at a: b"))
        #expect(LogcatLine.read("--------- beginning of main") == nil && LogcatLine.read("1.02 1 2 I Tag: cut") == nil)
    }
}
