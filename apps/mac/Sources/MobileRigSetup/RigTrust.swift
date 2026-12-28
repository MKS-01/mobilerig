import Foundation
import MobileRigShared
import MobileRigShell
import MobileRigStream

/// What this Mac keeps about a rig: who it is over SSH, and then the certificates that every later
/// connection is checked against. The files are under `~/.mobilerig`.
public struct RigTrust: Sendable {
    /// The SSH key this Mac shows a rig.
    public struct Key: Sendable {
        /// Its public half, without the comment.
        public let line: String
        /// Set when the key is the app's own, so the ssh config has to name it.
        let file: String?
        /// A key made just now. It is written only once the person has confirmed.
        let secret: String?
    }

    let home: URL
    private var folder: URL { home.appending(path: ".mobilerig") }

    public init(home: URL = .homeDirectory) { self.home = home }

    /// This Mac's name on its rigs, once it has one.
    public var callsign: String? {
        let name = read(folder.appending(path: "callsign"))?.trimmingCharacters(in: .whitespacesAndNewlines)
        return name.flatMap { Pairing.isCallsign($0) ? $0 : nil }
    }

    /// A name for a Mac that has none. Two Macs on one rig need different ones.
    public static func newCallsign(besides taken: [String] = []) -> String {
        ["bravo", "charlie", "delta", "echo", "foxtrot", "golf", "hotel", "juliett", "kilo", "lima", "mike",
            "november", "oscar", "papa", "quebec", "romeo", "sierra", "tango", "uniform", "victor", "whiskey", "zulu"]
            .map { "mac-" + $0 }.filter { !taken.contains($0) }.randomElement()!
    }

    public func isPinned(_ rig: String) -> Bool { read(folder.appending(path: "rigs/\(rig).crt")) != nil }

    /// The rig to open: the one asked for if it is pinned, or else any that is, whatever its name.
    public func rig(preferred: String?) -> String? {
        if let preferred, isPinned(preferred) { return preferred }
        let files = (try? FileManager.default.contentsOfDirectory(atPath: folder.appending(path: "rigs").path)) ?? []
        return files.filter { $0.hasSuffix(".crt") }.map { String($0.dropLast(4)) }.filter(Pairing.isCallsign).sorted().first
    }

    // MARK: Before pairing

    /// The key files SSH would try for this rig, and the public keys ssh-agent holds.
    private func offered(to rig: String) async throws -> (files: [String], agent: String) {
        let config = try await Shell.run("/usr/bin/ssh", ["-G", rig]).out
        let files = config.matches(of: /(?m)^identityfile (.+)$/).map { String($0.1) }.map { $0.hasPrefix("~") ? home.path + $0.dropFirst() : $0 }
        return (files, (try? await Shell.run("/usr/bin/ssh-add", ["-L"]).out) ?? "")
    }

    /// Every public key this Mac could have offered the rig.
    public func publicKeys(for rig: String) async throws -> [String] {
        let (known, agent) = try await offered(to: rig)
        let files = known.map { URL(filePath: $0 + ".pub") } + [ownKey.appendingPathExtension("pub")]
        return (files.compactMap(read) + [agent]).flatMap { $0.split(separator: "\n") }.compactMap { Self.withoutComment(String($0)) }
    }

    /// The key SSH would offer this rig, or a new one when this Mac has none.
    public func key(for rig: String) async throws -> Key {
        let (files, agent) = try await offered(to: rig)
        for path in files.filter({ $0.hasSuffix("ed25519") }) + files.filter({ !$0.hasSuffix("ed25519") }) {
            guard let line = read(URL(filePath: path + ".pub")).flatMap(Self.withoutComment) else { continue }
            if agent.contains(line) { return Key(line: line, file: nil, secret: nil) }
            // The public half alone is no use, unless ssh-agent holds the other. Nor is a key locked with a
            // passphrase: the app connects with nobody there to type it.
            if FileManager.default.fileExists(atPath: path), try await Shell.run("/usr/bin/ssh-keygen", ["-y", "-P", "", "-f", path]).ok {
                return Key(line: line, file: nil, secret: nil)
            }
        }
        if let line = read(ownKey.appendingPathExtension("pub")).flatMap(Self.withoutComment), read(ownKey) != nil {
            return Key(line: line, file: Self.ownKeyName, secret: nil)
        }
        let made = try Self.temporaryFolder()
        defer { try? FileManager.default.removeItem(at: made) }
        let file = made.appending(path: "key")
        let result = try await Shell.run("/usr/bin/ssh-keygen", ["-q", "-t", "ed25519", "-N", "", "-C", "", "-f", file.path])
        guard result.ok, let secret = read(file), let line = read(file.appendingPathExtension("pub")).flatMap(Self.withoutComment)
        else { throw Shell.Failure("This Mac could not make an SSH key.") }
        return Key(line: line, file: Self.ownKeyName, secret: secret)
    }

    // MARK: Once the person has confirmed

    /// Saves what the code proved. Nothing is written before this.
    public func save(_ rig: PairRig, at address: String, key: Key, as name: String) throws {
        let rigs = folder.appending(path: "rigs")
        try makeFolder(folder)
        try makeFolder(rigs)
        if let secret = key.secret {
            try write(secret, to: ownKey)
            try write(key.line + "\n", to: ownKey.appendingPathExtension("pub"))
        }
        let known = "mobilerig-\(rig.name) \(rig.hostKey)\n", knownFile = rigs.appending(path: "\(rig.name).known_hosts")
        // Another host key is a new or reinstalled rig: the certificate pinned before is dead.
        if let before = read(knownFile), before != known { try? FileManager.default.removeItem(at: rigs.appending(path: "\(rig.name).crt")) }
        try write(known, to: knownFile)
        try write(Self.trustBlock(rig, keyFile: key.file), to: rigs.appending(path: "\(rig.name).ssh"))
        let ssh = home.appending(path: ".ssh")
        try makeFolder(ssh)
        let config = ssh.appending(path: "config")
        // A config that is there but can't be read must not be written over.
        let now = FileManager.default.fileExists(atPath: config.path) ? try String(contentsOf: config, encoding: .utf8) : ""
        try write(Self.config(now, with: rig.name, at: address), to: config)
        try write(name + "\n", to: folder.appending(path: "callsign"))
    }

    /// The app's own SSH settings for a rig: its account, and only the host key that the code covered.
    static func trustBlock(_ rig: PairRig, keyFile: String?) -> String {
        """
        Host \(rig.name)
          User \(rig.account)
          HostKeyAlias mobilerig-\(rig.name)
          UserKnownHostsFile ~/.mobilerig/rigs/\(rig.name).known_hosts
          StrictHostKeyChecking yes

        """ + (keyFile.map { "  IdentityFile \($0)\n" } ?? "")
    }

    /// The person's own config with one line on top, so what pairing proved wins over any older entry, and
    /// the rig's address at the end if it has no entry yet.
    static func config(_ config: String, with rig: String, at address: String) -> String {
        let include = "Include ~/.mobilerig/rigs/*.ssh"
        let lines = config.split(separator: "\n", omittingEmptySubsequences: false)
        let hasEntry = lines.contains { line in
            let words = line.split(whereSeparator: \.isWhitespace)
            return words.first?.lowercased() == "host" && words.dropFirst().contains { $0 == rig }
        }
        let entry = hasEntry ? "" : "\nHost \(rig)\n  HostName \(address)\n"
        let gap = !entry.isEmpty && !config.isEmpty && !config.hasSuffix("\n") ? "\n" : ""
        return (lines.contains { $0 == include } ? "" : "\(include)\n\n") + config + gap + entry
    }

    // MARK: Certificates

    static let rigHome = "/var/mobilerig/.mobilerig"
    static let asMobileRig = "sudo -n -u _mobilerig"
    /// One rig and two Macs, as mobilerigd's own limit.
    public static let maxMacs = 2

    /// A rig that will not take this Mac however often it is asked.
    public struct Full: LocalizedError, Equatable {
        let rig: String
        let macs: Int
        public var errorDescription: String? { "\(rig) already serves \(macs) Macs, the most it is set to." }
    }

    /// The name to be let in under, given the names the rig holds certificates by. Another Mac's certificate
    /// is never replaced: if this name is its, this Mac takes another.
    static func place(_ name: String, isTaken: Bool, held: [String], on rig: String) throws -> String {
        let name = isTaken ? newCallsign(besides: held + [name]) : name
        let others = held.filter { $0 != name }
        guard others.count < maxMacs else { throw Full(rig: rig, macs: others.count) }
        return name
    }

    /// Swaps certificates over SSH. Each side makes its key where it stays, and only certificates cross.
    /// `mobilerigd` reads the Macs it knows when it starts, so it is started again.
    public func pin(_ rig: String) async throws {
        guard let name = callsign else { throw Shell.Failure("This Mac has no name yet. Pair again.") }
        func onRig(_ line: String, input: String? = nil) async throws -> String {
            let result = try await Shell.ssh(rig, line, input: input)
            guard result.ok else { throw Shell.Failure("\(rig): \(Shell.lastLine(result.err))") }
            return result.out
        }
        func asMobileRig(_ script: String, input: String? = nil) async throws -> String {
            try await onRig("cd /tmp && \(Self.asMobileRig) sh -c \(Shell.quoted(script))", input: input)
        }
        let address = try RigLink.address(of: rig)
        // Never fewer addresses than before: another Mac may reach the rig by one of them.
        let named = try await asMobileRig("cat \(Self.rigHome)/identity.san 2>/dev/null || true")
        var addresses = named.split(separator: ",").compactMap { $0.hasPrefix("IP:") ? String($0.dropFirst(3)) : nil }.filter(Self.isIPv4)
        if Self.isIPv4(address), !addresses.contains(address) { addresses.append(address) }

        let made = try await Shell.run("/bin/sh", ["-c", Self.identityScript(folder.path, name: name)])
        guard made.ok, let own = read(folder.appending(path: "identity.crt")) else { throw Shell.Failure("This Mac could not make its certificate.") }

        let held = try await asMobileRig("cat \(Self.rigHome)/peers/\(name).crt 2>/dev/null || true").trimmingCharacters(in: .whitespacesAndNewlines)
        let names = try await asMobileRig("ls \(Self.rigHome)/peers 2>/dev/null || true").split(separator: "\n")
            .filter { $0.hasSuffix(".crt") }.map { String($0.dropLast(4)) }
        let place = try Self.place(name, isTaken: !held.isEmpty && held != own.trimmingCharacters(in: .whitespacesAndNewlines), held: names, on: rig)
        // The rig knows a Mac by the file its certificate is in, so a new name needs no new certificate.
        if place != name { try write(place + "\n", to: folder.appending(path: "callsign")) }

        _ = try await asMobileRig(Self.identityScript(Self.rigHome, name: rig, addresses: addresses))
        let theirs = try await asMobileRig("cat \(Self.rigHome)/identity.crt")
        guard Keys.certificate(pem: theirs) != nil else { throw Shell.Failure("\(rig) sent no certificate.") }
        _ = try await asMobileRig("umask 077; cat > \(Self.rigHome)/peers/\(place).crt", input: own)
        try write(theirs, to: folder.appending(path: "rigs/\(rig).crt"))
        // Pairing before _mobilerig existed left its audit lines in the owner's home.
        _ = try await onRig(
            "f=$HOME/.mobilerig/pair-audit.log; if [ -s \"$f\" ]; then \(Self.asMobileRig) sh -c 'umask 077; cat >> \(Self.rigHome)/audit.log' < \"$f\" && rm \"$f\"; fi")
        // launchd starts it again at once.
        _ = try? await onRig("launchctl print system/\(RigSetup.service) >/dev/null 2>&1 && \(Self.asMobileRig) pkill -f \(Shell.quoted(RigSetup.server)) || true")
    }

    /// A P-256 key and its own certificate for 10 years, unless they are there. A new list of addresses
    /// makes a new certificate from the same key.
    static func identityScript(_ folder: String, name: String, addresses: [String] = []) -> String {
        precondition(Pairing.isCallsign(name) && addresses.allSatisfy(isIPv4))
        let names = addresses.map { "IP:\($0)" }.joined(separator: ",")
        return """
            set -e
            umask 077
            mkdir -p \(Shell.quoted(folder))/peers
            cd \(Shell.quoted(folder))
            if [ ! -f identity.key ]; then
              openssl ecparam -name prime256v1 -genkey -noout -out identity.key
              rm -f identity.crt
            fi
            if [ ! -f identity.crt ] || [ "$(cat identity.san 2>/dev/null)" != '\(names)' ]; then
              openssl req -new -x509 -key identity.key -out identity.crt -days 3650 -subj '/CN=\(name)' \(names.isEmpty ? "" : "-addext 'subjectAltName=\(names)'")
              printf '%s' '\(names)' > identity.san
            fi
            chmod 600 identity.key
            chmod 644 identity.crt
            """
    }

    static func isIPv4(_ text: String) -> Bool {
        text.wholeMatch(of: /\d{1,3}(\.\d{1,3}){3}/) != nil && text.split(separator: ".").allSatisfy { Int($0)! < 256 }
    }

    // MARK: Files

    private static let ownKeyName = "~/.mobilerig/ssh_ed25519"
    private var ownKey: URL { folder.appending(path: "ssh_ed25519") }

    static func withoutComment(_ line: String) -> String? {
        let key = line.split(whereSeparator: \.isWhitespace).prefix(2).joined(separator: " ")
        return Pairing.isSSHKey(key) ? key : nil
    }

    static func temporaryFolder() throws -> URL {
        let folder = FileManager.default.temporaryDirectory.appending(path: "mobilerig-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        return folder
    }

    private func read(_ file: URL) -> String? { try? String(contentsOf: file, encoding: .utf8) }

    /// For this account only.
    private func write(_ text: String, to file: URL) throws {
        // Through a link, so a config kept elsewhere stays a link.
        let file = file.resolvingSymlinksInPath()
        try Data(text.utf8).write(to: file, options: .atomic)
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: file.path)
    }

    private func makeFolder(_ url: URL) throws {
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
    }
}
