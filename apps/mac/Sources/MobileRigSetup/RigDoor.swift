import Foundation
import MobileRigShared
import MobileRigShell
import MobileRigStream
import Security

/// What the rig needs to let a Mac in, and what it does when the code was right.
public struct RigDoor: Sendable {
    let home: URL
    public init(home: URL = .homeDirectory) { self.home = home }

    private static let hostKey = "/etc/ssh/ssh_host_ed25519_key.pub"

    /// Remote Login, which a Mac uses to finish pairing and to send source for builds.
    public static func isRemoteLoginOn() async -> Bool {
        guard FileManager.default.fileExists(atPath: hostKey) else { return false }
        return (try? await Shell.run("/usr/bin/nc", ["-z", "-G", "2", Endpoints.Address.loopback, "\(Endpoints.Port.ssh)"]).ok) ?? false
    }

    /// Opens pairing on the Thunderbolt cable.
    public func open(as name: String) async throws -> RigPairing {
        guard let address = await Bridge.state().address else { throw Shell.Failure("Thunderbolt has no address on this Mac. Check the cable.") }
        guard let line = try? String(contentsOfFile: Self.hostKey, encoding: .utf8), let key = RigTrust.withoutComment(line),
            let rig = PairRig(name: name, account: NSUserName(), hostKey: key)
        else { throw Shell.Failure("Remote Login is off. Turn it on in System Settings › General › Sharing.") }
        let pairing = RigPairing(rig: rig, identity: try await Self.throwaway(name)) { mac in
            // Written down first: if that fails, nobody is let in.
            try await audit(mac.name, ok: true)
            do { try authorize(mac) } catch {
                try? await audit(mac.name, ok: false)
                throw error
            }
        } refused: { name in
            Task { try? await audit(name, ok: false) }
        }
        try await pairing.open(on: [address])
        return pairing
    }

    /// A certificate for one pairing window. Its key is off the disk before anyone can connect.
    static func throwaway(_ name: String) async throws -> SecIdentity {
        let folder = try RigTrust.temporaryFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let made = try await Shell.run("/bin/sh", ["-c", RigTrust.identityScript(folder.path, name: name)])
        guard made.ok, let key = try? String(contentsOf: folder.appending(path: "identity.key"), encoding: .utf8),
            let pem = try? String(contentsOf: folder.appending(path: "identity.crt"), encoding: .utf8),
            let identity = Keys.identity(key: key, certificate: pem)
        else { throw Shell.Failure("This Mac could not make a certificate for pairing.") }
        return identity
    }

    /// Adds the Mac's key to this account's authorized_keys, once.
    func authorize(_ mac: PairMac) throws {
        let folder = home.appending(path: ".ssh"), file = folder.appending(path: "authorized_keys").resolvingSymlinksInPath()
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        // A file that can't be read must not be written over: it holds the other keys.
        var now = FileManager.default.fileExists(atPath: file.path) ? try String(contentsOf: file, encoding: .utf8) : ""
        let isThere = now.split(separator: "\n").contains { !$0.trimmingCharacters(in: .whitespaces).hasPrefix("#") && $0.contains(mac.sshKey) }
        if !isThere {
            if !now.isEmpty, !now.hasSuffix("\n") { now += "\n" }
            try Data((now + "\(mac.sshKey) mobilerig-\(mac.name)\n").utf8).write(to: file, options: .atomic)
        }
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: file.path)
    }

    /// As `server/Sources/Server/Host/Audit.swift` reads it back.
    static func auditLine(_ action: String, _ target: String, ok: Bool) -> String {
        let time = Date.now.formatted(.iso8601.year().month().day().time(includingFractionalSeconds: true))
        return "{\"t\":\"\(time)Z\",\"action\":\"\(action)\",\"target\":\"\(target)\",\"ok\":\(ok)}".replacing("ZZ", with: "Z")
    }

    /// One line in the rig's audit log. Until _mobilerig exists it waits in the owner's home; `RigTrust.pin` moves it.
    func audit(_ target: String, ok: Bool, action: String = "pair") async throws {
        let line = Self.auditLine(action, target, ok: ok) + "\n"
        let log = "\(RigTrust.asMobileRig) sh -c 'umask 077; cat >> \(RigTrust.rigHome)/audit.log'"
        if home == .homeDirectory, try await Shell.script(log, input: line).ok { return }
        let folder = home.appending(path: ".mobilerig"), file = folder.appending(path: "pair-audit.log")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        if !FileManager.default.fileExists(atPath: file.path) {
            FileManager.default.createFile(atPath: file.path, contents: nil, attributes: [.posixPermissions: 0o600])
        }
        let handle = try FileHandle(forWritingTo: file)
        defer { try? handle.close() }
        try handle.seekToEnd()
        try handle.write(contentsOf: Data(line.utf8))
    }
}
