import Foundation
import Testing

@testable import MobileRigSetup

/// What the first run writes and reads, in a throwaway home.
final class SetupTests {
    private let home = FileManager.default.temporaryDirectory.appending(path: "mobilerig-home-\(UUID().uuidString)")
    private let rig = PairRig(name: "rig-alpha", account: "alpha", hostKey: "ssh-ed25519 \(String(repeating: "B", count: 68))")!

    init() throws { try FileManager.default.createDirectory(at: home.appending(path: ".ssh"), withIntermediateDirectories: true) }
    deinit { try? FileManager.default.removeItem(at: home) }

    @Test func `saving a rig keeps the person's own SSH config, and a new host key drops the old certificate`() throws {
        let trust = RigTrust(home: home)
        let mine = "Host *\n  ForwardAgent no"
        try mine.write(to: file(".ssh/config"), atomically: true, encoding: .utf8)
        let key = RigTrust.Key(line: "ssh-ed25519 \(String(repeating: "A", count: 68))", file: "~/.mobilerig/ssh_ed25519", secret: "secret")
        try trust.save(rig, at: "10.0.0.1", key: key, as: "mac-bravo")
        let once = try read(".ssh/config")
        #expect(once == "Include ~/.mobilerig/rigs/*.ssh\n\n\(mine)\n\nHost rig-alpha\n  HostName 10.0.0.1\n")
        let block = try read(".mobilerig/rigs/rig-alpha.ssh")
        #expect(block.contains("HostKeyAlias mobilerig-rig-alpha") && block.contains("StrictHostKeyChecking yes"))
        #expect(block.contains("UserKnownHostsFile ~/.mobilerig/rigs/rig-alpha.known_hosts"))
        #expect(try read(".mobilerig/rigs/rig-alpha.known_hosts") == "mobilerig-rig-alpha \(rig.hostKey)\n")
        #expect(try FileManager.default.attributesOfItem(atPath: file(".mobilerig/ssh_ed25519").path)[.posixPermissions] as? Int == 0o600)
        #expect(trust.callsign == "mac-bravo" && !trust.isPinned("rig-alpha"))

        // The same rig again changes nothing, and keeps its certificate.
        try "pinned".write(to: file(".mobilerig/rigs/rig-alpha.crt"), atomically: true, encoding: .utf8)
        try trust.save(rig, at: "10.0.0.1", key: key, as: "mac-bravo")
        #expect(try read(".ssh/config") == once && trust.isPinned("rig-alpha"))
        let other = PairRig(name: "rig-alpha", account: "alpha", hostKey: "ssh-ed25519 \(String(repeating: "C", count: 68))")!
        try trust.save(other, at: "10.0.0.1", key: key, as: "mac-bravo")
        #expect(!trust.isPinned("rig-alpha"))

        // A pinned rig is found whatever its name is.
        #expect(trust.rig(preferred: "rig-alpha") == nil)
        try "pinned".write(to: file(".mobilerig/rigs/rig-zulu.crt"), atomically: true, encoding: .utf8)
        #expect(trust.rig(preferred: nil) == "rig-zulu" && trust.rig(preferred: "rig-alpha") == "rig-zulu")
    }

    @Test func `a key locked with a passphrase is passed over`() async throws {
        for (name, type, passphrase) in [("id_ed25519", "ed25519", "locked"), ("id_rsa", "rsa", "")] {
            let made = try await Shell.run("/usr/bin/ssh-keygen", ["-q", "-t", type, "-N", passphrase, "-C", "", "-f", file(".ssh/\(name)").path])
            #expect(made.ok)
        }
        // A rig with no entry of its own, so SSH offers its usual files.
        let key = try await RigTrust(home: home).key(for: "rig-nobody")
        #expect(key.line == RigTrust.withoutComment(try read(".ssh/id_rsa.pub")))
    }

    @Test func `a taken name is swapped for a free one, and a full rig turns the Mac away`() throws {
        #expect(try RigTrust.place("mac-bravo", isTaken: false, held: ["mac-bravo", "mac-delta"], on: "rig-alpha") == "mac-bravo")
        let other = try RigTrust.place("mac-bravo", isTaken: true, held: ["mac-bravo"], on: "rig-alpha")
        #expect(other != "mac-bravo" && Pairing.isCallsign(other))
        for isTaken in [false, true] {
            #expect(throws: RigTrust.Full.self) {
                try RigTrust.place("mac-bravo", isTaken: isTaken, held: isTaken ? ["mac-bravo", "mac-delta"] : ["mac-delta", "mac-echo"], on: "rig-alpha")
            }
        }
    }

    @Test func `a download that failed or was cut short is not taken for ready`() {
        let running = "/usr/sbin/cron\n\(RigSetup.toolsCommand)\n"
        #expect(RigSetup.tools(status: "done\n", commands: "") == .done)
        #expect(RigSetup.tools(status: "installing Homebrew\n", commands: running) == .going("installing Homebrew"))
        #expect(RigSetup.tools(status: "failed: no network\n", commands: running) == .failed("no network"))
        // The rig restarted halfway, and a command that only names the script is not the installer.
        #expect(RigSetup.tools(status: "installing Homebrew", commands: "grep \(RigSetup.toolsCommand)") == .stopped)
        #expect(RigSetup.tools(status: nil, commands: "") == .stopped)
    }

    @Test func `the root script keeps the server where only root and the owner can write, and starts one installer`() async throws {
        let script = try String(contentsOf: URL(filePath: #filePath).appending(path: "../../../Rig/system.sh").standardizedFileURL, encoding: .utf8)
        #expect(RigSetup.shared.hasPrefix("/Library/Application Support/"))
        #expect(script.contains("SUPPORT=\"\(RigSetup.shared.dropLast("/server".count))\"") && script.contains("SERVER=\"$SUPPORT/server\""))
        #expect(script.contains("chown \"$OWNER\" \"$SERVER\""))
        // The one sudo rule: run as _mobilerig, never as root, and checked before it is installed.
        #expect(script.contains("echo \"$OWNER ALL=(_mobilerig) NOPASSWD: ALL\" >\"$rule\"") && script.matches(of: /ALL=\(/).count == 1)
        let checked = try #require(script.range(of: "visudo -cf \"$rule\"")), installed = try #require(script.range(of: "install -m 0440"))
        #expect(checked.upperBound < installed.lowerBound)
        let guardLine = "if ps -axww -o command= | grep -xF \"/bin/bash $SUPPORT/tools.sh\" >/dev/null; then exit 0; fi"
        let stop = try #require(script.range(of: guardLine)), write = try #require(script.range(of: "cat >\"$SUPPORT/tools.sh\""))
        #expect(stop.upperBound < write.lowerBound)
        // Uninstalling takes off the same folder and service.
        let uninstall = try String(contentsOf: URL(filePath: #filePath).appending(path: "../../../Rig/uninstall.sh").standardizedFileURL, encoding: .utf8)
        #expect(uninstall.contains("SUPPORT=\"\(RigSetup.shared.dropLast("/server".count))\"") && uninstall.contains("SERVICE=\(RigSetup.service)\n"))

        // The folder has a space in its name, and a file that can't be copied stops the rest.
        let from = home.appending(path: "the app"), to = home.appending(path: "Application Support")
        for folder in [from, to] { try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true) }
        #expect(try await !Shell.script(RigSetup.copyLine(from: from.path, to: to.path)).ok)
        try "server".write(to: from.appending(path: "mobilerigd"), atomically: true, encoding: .utf8)
        #expect(try await Shell.script(RigSetup.copyLine(from: from.path, to: to.path)).ok)
        #expect(try read("Application Support/mobilerigd") == "server")
        // The phone program goes along, when the app has it.
        try "jar".write(to: from.appending(path: "mobilerig-android.jar"), atomically: true, encoding: .utf8)
        #expect(try await Shell.script(RigSetup.copyLine(from: from.path, to: to.path)).ok)
        #expect(try read("Application Support/mobilerig-android.jar") == "jar")
        try FileManager.default.removeItem(at: from.appending(path: "mobilerig-android.jar"))
        #expect(try await Shell.script(RigSetup.copyLine(from: from.path, to: to.path)).ok)
        #expect(!FileManager.default.fileExists(atPath: to.appending(path: "mobilerig-android.jar").path))
    }

    @Test func `a first run that was quit halfway is gone back to`() {
        #expect(Role.resolve(saved: nil, unfinished: "rig-alpha", isPinned: true) == nil)
        #expect(Role.resolve(saved: "mac", unfinished: "rig-alpha", isPinned: true) == nil)
        #expect(Role.resolve(saved: nil, unfinished: nil, isPinned: true) == .mac)
        // Reset with a second rig still pinned: it asks again.
        #expect(Role.resolve(saved: nil, unfinished: nil, isPinned: true, wasReset: true) == nil)
        #expect(Role.resolve(saved: "rig", unfinished: "rig-alpha", isPinned: false) == .rig)
    }

    @Test func `a new address re-issues the certificate from the same key`() async throws {
        let folder = try RigTrust.temporaryFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        func make(_ addresses: [String]) async throws -> (key: Data, certificate: Data) {
            let script = RigTrust.identityScript(folder.path, name: "rig-alpha", addresses: addresses)
            #expect(try await Shell.run("/bin/sh", ["-c", script]).ok)
            return (try Data(contentsOf: folder.appending(path: "identity.key")), try Data(contentsOf: folder.appending(path: "identity.crt")))
        }
        let first = try await make(["10.0.0.1"])
        #expect(try await make(["10.0.0.1"]) == first)
        let second = try await make(["10.0.0.1", "10.0.0.3"])
        #expect(second.key == first.key && second.certificate != first.certificate)
        let shown = try await Shell.run("/usr/bin/openssl", ["x509", "-noout", "-text", "-in", folder.appending(path: "identity.crt").path]).out
        #expect(shown.contains("IP Address:10.0.0.1, IP Address:10.0.0.3"))
        // It goes into a shell script, so anything but an address stops the app first.
        await #expect(processExitsWith: .failure) {
            _ = RigTrust.identityScript("/nowhere", name: "rig-alpha", addresses: ["10.0.0.1; rm -rf ~"])
        }
    }

    @Test func `a rig that serves the local network is noticed before setup replaces its server`() {
        let byHand = "/opt/homebrew/bin/bun apps/daemon/src/index.ts --bind 10.0.0.1"
        #expect(!RigSetup.servesNetwork(certificate: "IP:10.0.0.1", commands: byHand))
        #expect(RigSetup.servesNetwork(certificate: "IP:10.0.0.1,IP:192.0.2.7", commands: ""))
        #expect(RigSetup.servesNetwork(certificate: "", commands: byHand + " --lan"))
    }

    @Test func `sending a project keeps signing keys here, and removes only what an earlier send put there`() async throws {
        let folder = home.appending(path: "app"), there = home.appending(path: "rig copy")
        for (path, text) in [
            ("mobilerig.toml", "[project]\nname = \"field-notes\"\n"), (".gitignore", "ignored.txt\ndebug.keystore\n"), ("src/a b.kt", "a"),
            (".env", "s"), ("app/Release.KEYSTORE", "s"), ("src/nl\nkey.pem", "s"), ("app/debug.keystore", "public"), ("local.properties", "s"), ("ignored.txt", "s"),
        ] {
            let file = folder.appending(path: path)
            try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            try text.write(to: file, atomically: true, encoding: .utf8)
        }
        let project = try Project(folder: folder)
        #expect(project.name == "field-notes")
        // Not a git repository yet: nothing may be sent without its ignore rules.
        await #expect(throws: (any Error).self) { try await project.files() }
        #expect(try await Shell.run("/usr/bin/git", ["init", "-q"], in: folder.path).ok)
        try FileManager.default.createSymbolicLink(atPath: folder.appending(path: "dangling").path, withDestinationPath: "nowhere")
        #expect(try await project.files().sent.sorted() == [".gitignore", "app/debug.keystore", "mobilerig.toml", "src/a b.kt"])
        #expect(Project.name(inRecipe: "x = \"\"\"\n[project]\nname = \"other\"\n\"\"\"\n[ project ]\nname = \"mine\"") == "mine")
        #expect(Project.name(inRecipe: "[project]\nname = \"../x\"") == nil)
        // A prompt arrives in Claude Code as written, and a long build's output is cut to what its link takes.
        let link = try #require(AIPrompt.claudeCode("a+b & c", in: folder))
        #expect(link.absoluteString.hasSuffix("&q=a%2Bb%20%26%20c"))
        let fix = AIPrompt.fixBuild(1, error: nil, output: Array(repeating: String(repeating: "x", count: 300), count: 100) + ["why"])
        #expect(fix.count <= AIPrompt.limit && fix.hasSuffix("why"))

        for path in ["src/old.kt", "node_modules/kept.js", "src/a.kt"] {
            let file = there.appending(path: path)
            try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            try "x".write(to: file, atomically: true, encoding: .utf8)
        }
        let sent = home.appending(path: "rig copy.files")
        try "src/a.kt\nsrc/old.kt\n".write(to: sent, atomically: true, encoding: .utf8)
        let pruned = try await Shell.run("/bin/sh", ["-c", Project.prune, "sh", there.path, sent.path], input: "src/a.kt\0")
        #expect(pruned.ok)
        #expect(!FileManager.default.fileExists(atPath: there.appending(path: "src/old.kt").path))
        #expect(FileManager.default.fileExists(atPath: there.appending(path: "src/a.kt").path))
        #expect(FileManager.default.fileExists(atPath: there.appending(path: "node_modules/kept.js").path))

        // Through changes of kind and of case, and never through a link.
        let tricky = home.appending(path: "tricky"), outside = home.appending(path: "outside")
        for path in ["tricky/was-folder/a", "tricky/was-file", "tricky/Main.kt", "tricky/built.o", "outside/keep"] {
            let file = home.appending(path: path)
            try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            try "x".write(to: file, atomically: true, encoding: .utf8)
        }
        try FileManager.default.createSymbolicLink(at: tricky.appending(path: "link"), withDestinationURL: outside)
        try "Main.kt\nlink/keep\nwas-file\nwas-folder/a\n".write(to: sent, atomically: true, encoding: .utf8)
        let changed = try await Shell.run("/bin/sh", ["-c", Project.prune, "sh", tricky.path, sent.path], input: "main.kt\0was-file/b\0was-folder\0")
        #expect(changed.ok)
        #expect(try FileManager.default.contentsOfDirectory(atPath: tricky.path).sorted() == ["built.o", "link"])
        #expect(FileManager.default.fileExists(atPath: outside.appending(path: "keep").path))
        for key in ["release.pfx", "upload.pk8", "release.bks", "key.properties", "upload.jks"] { #expect(!Project.mayLeaveThisMac(key)) }
    }

    @Test func `a reset removes only the named Mac and its keys, and fails when it cannot`() async throws {
        let rigHome = home.appending(path: "rig home"), peers = rigHome.appending(path: "peers")
        try FileManager.default.createDirectory(at: peers, withIntermediateDirectories: true)
        for name in ["mac-bravo", "mac-delta"] { try "cert".write(to: peers.appending(path: "\(name).crt"), atomically: true, encoding: .utf8) }
        try "{}".write(to: rigHome.appending(path: "names.json"), atomically: true, encoding: .utf8)
        #expect(try await Shell.script(Reset.unpairScript(rigHome.path, names: ["mac-bravo"])).ok)
        #expect(!FileManager.default.fileExists(atPath: rigHome.appending(path: "names.json").path))
        #expect(try FileManager.default.contentsOfDirectory(atPath: peers.path) == ["mac-delta.crt"])

        // Devices go only with the last Mac: another one may be using them.
        let killed = home.appending(path: "killed")
        let stubs = "pkill() { echo \"$*\" >> \(Shell.quoted(killed.path)); }; pgrep() { return 1; }; sleep() { :; };"
        let settle = stubs + Reset.settleScript(asMobileRig: "", home: rigHome.path)
        let pause = rigHome.appending(path: "paused").path
        #expect(FileManager.default.createFile(atPath: pause, contents: nil))
        #expect(try await Shell.script(settle).ok)
        // A pause stays while a Mac does, and goes with the last one.
        #expect(FileManager.default.fileExists(atPath: pause))
        #expect(try !read("killed").contains("-u _mobilerig"))
        try FileManager.default.removeItem(at: peers.appending(path: "mac-delta.crt"))
        #expect(try await Shell.script(settle).ok)
        #expect(try read("killed").contains("-u _mobilerig"))
        #expect(!FileManager.default.fileExists(atPath: pause))
        // A device that will not die is a failure, not a quiet reset.
        #expect(try await Shell.script(stubs + "pgrep() { return 0; }; " + Reset.killScript(asMobileRig: "")).ok == false)
        #expect(try read("killed").contains("-KILL -u _mobilerig"))
        // Nor is a refused sudo, though pkill and sudo say it with the same 1.
        #expect(try await Shell.script("refused() { return 1; }; " + stubs + Reset.killScript(asMobileRig: "refused")).ok == false)
        try "cert".write(to: peers.appending(path: "mac-delta.crt"), atomically: true, encoding: .utf8)

        let mine = "ssh-ed25519 \(String(repeating: "A", count: 68))", other = "ssh-ed25519 \(String(repeating: "B+/", count: 23))"
        let keys = "\(mine) mobilerig-mac-bravo\n\(other) mobilerig-mac-delta\n\(mine) added by hand\n"
        #expect(Reset.named(in: keys) == ["mac-bravo", "mac-delta"])
        let authorized = Shell.quoted(file(".ssh/authorized_keys").path)
        for (held, left) in [([mine], "\(other) mobilerig-mac-delta\n\(mine) added by hand\n"), (nil, "\(mine) added by hand\n"), ([], keys)] {
            try keys.write(to: file(".ssh/authorized_keys"), atomically: true, encoding: .utf8)
            #expect(try await Shell.script(Reset.dropKeys(held, from: authorized)).ok)
            #expect(try read(".ssh/authorized_keys") == left)
        }

        // A file that is only read-only still loses the key.
        try FileManager.default.setAttributes([.posixPermissions: 0o400], ofItemAtPath: file(".ssh/authorized_keys").path)
        #expect(try await Shell.script(Reset.dropKeys(from: authorized)).ok)
        #expect(try read(".ssh/authorized_keys") == "\(mine) added by hand\n")
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: file(".ssh/authorized_keys").path)
        try keys.write(to: file(".ssh/authorized_keys"), atomically: true, encoding: .utf8)

        // Neither folder can be written: both say so, and nothing is lost.
        for folder in [peers, file(".ssh")] { try FileManager.default.setAttributes([.posixPermissions: 0o500], ofItemAtPath: folder.path) }
        defer { for folder in [peers, file(".ssh")] { try? FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: folder.path) } }
        #expect(try await !Shell.script(Reset.unpairScript(rigHome.path, names: ["mac-delta"])).ok)
        #expect(try await !Shell.script(Reset.dropKeys(from: authorized)).ok)
        #expect(try read(".ssh/authorized_keys") == keys)
        let log = try read("rig home/audit.log")
        #expect(log.contains(#""action":"unpair","target":"mac-bravo","ok":true"#) && log.contains(#""target":"mac-delta","ok":false"#))
    }

    @Test func `the rig's own numbers are read as the server reads them`() throws {
        let vmStat = """
            Mach Virtual Memory Statistics: (page size of 16384 bytes)
            Pages wired down:                          100.
            Pages purgeable:                            10.
            "Translation faults":                   123456.
            Anonymous pages:                           210.
            Pages occupied by compressor:               50.
            """
        let memory = try #require(HostStats.memory(vmStat: vmStat, pressure: "2\n", total: 1 << 36))
        #expect(memory.usedBytes == (200 + 100 + 50) * 16384 && memory.pressure == .warn)
        let processes = "4194 /sdk/emulator/qemu/darwin-aarch64/qemu-system-aarch64-headless -avd Pixel_8 -no-window\n  900 launchd_sim /x/launchd_bootstrap.plist\n  10 grep qemu-system -avd fake"
        #expect(HostStats.devices(processes, footprints: "qemu-system [4194]: 64-bit    Footprint: 2770769320 B (16384 bytes per page)\n") == [.init(name: "Pixel 8", bytes: 2_770_769_320), .init(name: "1 iOS simulator", bytes: nil)])
    }

    @Test func `a complaint shown on screen names no account, address or home folder`() {
        #expect(Shell.lastLine("alpha@10.0.0.1: Permission denied (publickey).") == "<address>: Permission denied (publickey).")
        #expect(Shell.lastLine("Warning\nalpha@rig-alpha: Permission denied for /Users\("/")alpha/key") == "rig-alpha: Permission denied for ~/key")
        for brew in ["Error: openjdk@21: no bottle for openjdk@17", "/opt/homebrew/opt/openjdk@21/libexec is missing", "Cellar/python@3.12/3.12.1, openjdk@21_1"] {
            #expect(Shell.lastLine(brew) == brew)
        }
    }

    @Test func `a Mac is let in once, and the other keys stay`() throws {
        let door = RigDoor(home: home), mac = PairMac(name: "mac-bravo", sshKey: "ssh-ed25519 \(String(repeating: "A", count: 68))")!
        try "ssh-ed25519 other".write(to: file(".ssh/authorized_keys"), atomically: true, encoding: .utf8)
        try door.authorize(mac)
        try door.authorize(mac)
        #expect(try read(".ssh/authorized_keys") == "ssh-ed25519 other\n\(mac.sshKey) mobilerig-mac-bravo\n")
    }

    @Test func `the audit line is the one the rig server reads`() async throws {
        try await RigDoor(home: home).audit("mac-bravo", ok: true)
        struct Line: Decodable { let t, action, target: String; let ok: Bool }
        let line = try JSONDecoder().decode(Line.self, from: Data(read(".mobilerig/pair-audit.log").utf8))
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

    @Test func `this Mac's server gives its port, and one that says nothing is ended`() async throws {
        #expect(LocalServer.port(in: "mobilerigd this-mac: 1 listener(s), port 62798, 1 pinned peer(s)") == 62798)
        let silent = Process(), said = Pipe()
        (silent.executableURL, silent.arguments, silent.standardOutput) = (URL(filePath: "/bin/sleep"), ["20"], said)
        try silent.run()
        let began = ContinuousClock.now
        #expect(await LocalServer.port(said.fileHandleForReading, of: silent.processIdentifier, within: .milliseconds(300)) == nil)
        #expect(ContinuousClock.now - began < .seconds(10))
    }

    private func file(_ path: String) -> URL { home.appending(path: path) }
    private func read(_ path: String) throws -> String { try String(contentsOf: file(path), encoding: .utf8) }
}
