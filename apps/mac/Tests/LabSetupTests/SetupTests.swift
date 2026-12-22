import Foundation
import Testing

@testable import LabSetup

/// What the first run writes and reads, in a throwaway home.
final class SetupTests {
    private let home = FileManager.default.temporaryDirectory.appending(path: "mml-home-\(UUID().uuidString)")
    private let rig = PairRig(name: "rig-alpha", account: "alpha", hostKey: "ssh-ed25519 \(String(repeating: "B", count: 68))")!

    init() throws { try FileManager.default.createDirectory(at: home.appending(path: ".ssh"), withIntermediateDirectories: true) }
    deinit { try? FileManager.default.removeItem(at: home) }

    @Test func `saving a rig keeps the person's own SSH config, and a new host key drops the old certificate`() throws {
        let trust = RigTrust(home: home)
        let mine = "Host *\n  ForwardAgent no"
        try mine.write(to: file(".ssh/config"), atomically: true, encoding: .utf8)
        let key = RigTrust.Key(line: "ssh-ed25519 \(String(repeating: "A", count: 68))", file: "~/.mml/ssh_ed25519", secret: "secret")
        try trust.save(rig, at: "10.0.0.1", key: key, as: "mac-bravo")
        let once = try read(".ssh/config")
        #expect(once == "Include ~/.mml/rigs/*.ssh\n\n\(mine)\n\nHost rig-alpha\n  HostName 10.0.0.1\n")
        #expect(try read(".mml/rigs/rig-alpha.ssh").contains("HostKeyAlias mml-rig-alpha"))
        #expect(try read(".mml/rigs/rig-alpha.known_hosts") == "mml-rig-alpha \(rig.hostKey)\n")
        #expect(try FileManager.default.attributesOfItem(atPath: file(".mml/ssh_ed25519").path)[.posixPermissions] as? Int == 0o600)
        #expect(trust.callsign == "mac-bravo" && !trust.isPinned("rig-alpha"))

        // The same rig again changes nothing, and keeps its certificate.
        try "pinned".write(to: file(".mml/rigs/rig-alpha.crt"), atomically: true, encoding: .utf8)
        try trust.save(rig, at: "10.0.0.1", key: key, as: "mac-bravo")
        #expect(try read(".ssh/config") == once && trust.isPinned("rig-alpha"))
        let other = PairRig(name: "rig-alpha", account: "alpha", hostKey: "ssh-ed25519 \(String(repeating: "C", count: 68))")!
        try trust.save(other, at: "10.0.0.1", key: key, as: "mac-bravo")
        #expect(!trust.isPinned("rig-alpha"))
    }

    @Test func `a Mac is let in once, and the other keys stay`() throws {
        let door = RigDoor(home: home), mac = PairMac(name: "mac-bravo", sshKey: "ssh-ed25519 \(String(repeating: "A", count: 68))")!
        try "ssh-ed25519 other".write(to: file(".ssh/authorized_keys"), atomically: true, encoding: .utf8)
        try door.authorize(mac)
        try door.authorize(mac)
        #expect(try read(".ssh/authorized_keys") == "ssh-ed25519 other\n\(mac.sshKey) mml-mac-bravo\n")
    }

    @Test func `the audit line is the one the rig server reads`() async throws {
        try await RigDoor(home: home).audit("mac-bravo", ok: true)
        struct Line: Decodable { let t, action, target: String; let ok: Bool }
        let line = try JSONDecoder().decode(Line.self, from: Data(read(".mml/pair-audit.log").utf8))
        #expect(line.action == "pair" && line.target == "mac-bravo" && line.ok)
        #expect(line.t.wholeMatch(of: /\d{4}-\d\d-\d\dT\d\d:\d\d:\d\d\.\d{3}Z/) != nil)
    }

    @Test func `Google's terms are hashed as Android's tools do it`() throws {
        let xml = "<r><license id=\"other\">No</license><license id=\"terms\" type=\"text\">Terms\n\n1. One  line \n that &amp; goes\non.\n\n  2. Two\n</license></r>"
        let terms = try #require(AndroidTerms.read("terms", from: Data(xml.utf8)))
        #expect(terms.text == "Terms\n\n1. One line that & goes on.\n\n2. Two")
        try AndroidTerms.accept([terms], home: home)
        // Only the terms the app shows count.
        #expect(AndroidTerms.accepted(home: home).isEmpty)
    }

    @Test func `a script reaches the root shell as it is`() async throws {
        let script = "echo \"$1|$2\"; echo 'it'\"'\"'s \\\\ $((1 + 1))'"
        let result = try await Shell.run("/bin/sh", ["-c", Shell.line(script, ["a b", "it's"])])
        #expect(result.out == "a b|it's\nit's \\\\ $((1 + 1))\n")
    }

    @Test func `the cable's address is read, but not one macOS made up`() {
        #expect(Bridge.read("\tinet 169.254.3.4 netmask\n\tstatus: active") == Bridge.State(isConnected: true, address: nil))
        #expect(Bridge.read("\tinet 10.0.0.2 netmask\n\tstatus: inactive") == Bridge.State(isConnected: false, address: "10.0.0.2"))
    }

    @Test func `the phone mirroring file is the one the rig server asks for`() throws {
        let repo = URL(filePath: #filePath).appending(path: "../../../../..").standardizedFileURL
        let pinned = try String(contentsOf: repo.appending(path: "packages/stream/src/scrcpy.ts"), encoding: .utf8)
        #expect(pinned.contains("SCRCPY_VERSION = \"\(RigSetup.scrcpy)\"") && pinned.contains(RigSetup.scrcpySum))
    }

    private func file(_ path: String) -> URL { home.appending(path: path) }
    private func read(_ path: String) throws -> String { try String(contentsOf: file(path), encoding: .utf8) }
}
