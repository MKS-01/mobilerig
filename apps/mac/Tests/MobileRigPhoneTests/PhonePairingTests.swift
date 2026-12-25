import Foundation
import Testing

@testable import MobileRigPhone

/// Against a stand-in `adb`, which writes down what it was given.
@Suite(.timeLimit(.minutes(1)))
struct PhonePairingTests {
    @Test func `only the phone that scanned is paired, and failures name no phone`() async throws {
        do {
            let pairing = PhonePairing()
            #expect(pairing.code.wholeMatch(of: /WIFI:T:ADB;S:mobilerig-[0-9a-f]{8};P:[0-9a-f]{16};;/) != nil)
            let password = String(try #require(pairing.code.firstMatch(of: /P:([0-9a-f]+);/)).1)
            // Another phone's offer, then ours with something that is not an address, then ours.
            let adb = try FakeAdb(services: """
                other\t_adb-tls-pairing._tcp\t192.0.2.9:1111
                \(pairing.name)\t_adb-tls-pairing._tcp\t--help:1
                \(pairing.name)\t_adb-tls-pairing._tcp\t192.0.2.7:37000
                adb-SERIAL-x\t_adb-tls-connect._tcp\t192.0.2.7:41000
                """, pair: "Successfully paired to 192.0.2.7:37000 [guid=adb-SERIAL-x]")
            // Told before it starts looking for the connection.
            let phone = try await pairing.pair(adb: adb.path, every: .milliseconds(10)) { _ in
                #expect(adb.arguments.last == "pair 192.0.2.7:37000")
            }
            #expect(phone.id.wholeMatch(of: /wifi-[0-9a-f]{8}/) != nil && !phone.id.contains("SERIAL"))
            #expect(phone.serial == "192.0.2.7:41000")
            #expect(adb.arguments == ["mdns services", "pair 192.0.2.7:37000", "devices", "mdns services", "connect 192.0.2.7:41000"])
            #expect(adb.input == "\(password)\n")
            // Found again by its id alone, wherever it says it is now.
            #expect(await Adb.address(of: phone.id, adb: adb.path) == "192.0.2.7:41000")
        }
        do {
            let pairing = PhonePairing()
            let silent = try FakeAdb(services: "", pair: "")
            await #expect(throws: PhonePairing.Problem.notScanned) {
                try await pairing.pair(adb: silent.path, within: .milliseconds(50), every: .milliseconds(10))
            }
            let refusing = try FakeAdb(services: "\(pairing.name)\t_adb-tls-pairing._tcp\t192.0.2.7:37000", pair: "Failed: wrong password to 192.0.2.7")
            let error = await #expect(throws: PhonePairing.Problem.refused) { try await pairing.pair(adb: refusing.path, every: .milliseconds(10)) }
            #expect(error?.localizedDescription.contains("192.0.2") == false)
        }
    }
}

private struct FakeAdb {
    private let folder = FileManager.default.temporaryDirectory.appending(path: "mobilerig-adb-\(UUID().uuidString)")
    var path: String { folder.appending(path: "adb").path }
    var arguments: [String] { read("arguments").split(separator: "\n").map(String.init) }
    var input: String { read("input") }

    init(services: String, pair: String) throws {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try services.write(to: folder.appending(path: "services"), atomically: true, encoding: .utf8)
        try pair.write(to: folder.appending(path: "pair"), atomically: true, encoding: .utf8)
        try """
            #!/bin/sh
            echo "$*" >> '\(folder.path)/arguments'
            case "$1" in
              mdns) cat '\(folder.path)/services' ;;
              pair) cat > '\(folder.path)/input'; cat '\(folder.path)/pair' ;;
              connect) echo "connected to $2" ;;
              devices) echo "List of devices attached" ;;
            esac
            """.write(toFile: path, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: path)
    }

    private func read(_ name: String) -> String { (try? String(contentsOf: folder.appending(path: name), encoding: .utf8)) ?? "" }
}
