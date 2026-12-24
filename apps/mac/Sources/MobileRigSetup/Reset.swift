import Foundation
import MobileRigStream

/// Back to the start: the two Macs forget each other. The tools, the devices and the build user stay.
public enum Reset {
    /// Run as `_mobilerig`. Each Mac loses its certificate and is written down; one that stays fails the script.
    static func unpairScript(_ folder: String, names: [String]) -> String {
        precondition(names.allSatisfy(Pairing.isCallsign))
        let folder = Shell.quoted(folder)
        func line(_ name: String, ok: Bool) -> String {
            "printf '%s\\n' \(Shell.quoted(RigDoor.auditLine("unpair", name, ok: ok))) >> \(folder)/audit.log"
        }
        // A line that can't be written stops nothing: a full disk must not keep a Mac let in.
        // The names go too: a Mac still paired says its own again.
        return (["umask 077", "rm -f \(folder)/names.json"] + names.map {
            "if rm -f \(folder)/peers/\($0).crt; then \(line($0, ok: true)); else bad=1; \(line($0, ok: false)); fi"
        } + ["[ -z \"$bad\" ]"]).joined(separator: "; ")
    }

    /// Takes out keys that pairing added, which it marks `mobilerig-`: these ones, or with no list every one.
    static func dropKeys(_ keys: [String]? = nil, from file: String) -> String {
        let held = " " + (keys ?? []).compactMap { $0.split(separator: " ").dropFirst().first.map(String.init) }.joined(separator: " ") + " "
        let keep = keys == nil ? "$3 !~ /^mobilerig-/" : "!($3 ~ /^mobilerig-/ && index(k, \" \" $2 \" \"))"
        // A copy with the same owner and mode takes the lines, then the file's place: it is never half written.
        return """
            f=\(file); if [ -f "$f" ]; then f=$(readlink -f "$f") && rm -f "$f.mobilerig" && cp -p "$f" "$f.mobilerig" && chmod u+w "$f.mobilerig" && awk -v k=\(Shell.quoted(held)) '\(keep)' "$f" > "$f.mobilerig" && mv -f "$f.mobilerig" "$f"; fi
            """
    }

    /// Run after the certificates are gone. With a Mac still paired, only the server starts again, to
    /// forget the other. With none, all of `_mobilerig`'s work stops: devices and builds outlive the server.
    static func settleScript(asMobileRig: String = RigTrust.asMobileRig, home: String = RigTrust.rigHome) -> String {
        // pkill's 1 says nothing was running; a refused sudo is caught by the first command.
        let server = "\(asMobileRig) pkill -f \(Shell.quoted(RigSetup.server)); [ $? -le 1 ] && { \(asMobileRig) pkill -f 'daemon/src/index.ts'; [ $? -le 1 ]; }"
        let isPaired = Shell.quoted("ls \(Shell.quoted("\(home)/peers"))/*.crt >/dev/null 2>&1")
        // With no Mac left a pause goes too: a rig set up again starts out running.
        let alone = "\(RigSetup.pauseScript(false, asMobileRig: asMobileRig, folder: home)) && { \(stopAllScript(asMobileRig: asMobileRig)); }"
        return "\(asMobileRig) true && if \(asMobileRig) sh -c \(isPaired); then \(server); else \(alone); fi"
    }

    /// Ends all of `_mobilerig`'s work, and fails if a device outlives it. launchd starts the server again.
    static func stopAllScript(asMobileRig: String = RigTrust.asMobileRig, signal: String = "TERM") -> String {
        let devices = "pgrep -u _mobilerig -f 'qemu-system|launchd_sim' >/dev/null"
        // An emulator takes a few seconds to save itself and go.
        let wait = "i=0; while \(devices) && [ $i -lt 40 ]; do sleep 0.5; i=$((i+1)); done"
        // A build may ignore TERM, so what is left a moment later is forced.
        let force = signal == "KILL" ? "" : "sleep 1; \(asMobileRig) pkill -9 -u _mobilerig; sleep 1; "
        let check = "! \(devices) || { echo 'A device is still running.' >&2; false; }"
        return "\(asMobileRig) pkill -\(signal) -u _mobilerig; [ $? -le 1 ] && { \(wait); \(force)\(check); }"
    }

    /// pkill's 1 also means sudo refused, so that is asked first and fails the whole script.
    static func killScript(asMobileRig: String = RigTrust.asMobileRig) -> String {
        "\(asMobileRig) true && { \(stopAllScript(asMobileRig: asMobileRig, signal: "KILL")); }"
    }

    /// The rig's kill switch: no saving and no asking.
    public static func killDevices() async throws {
        let result = try await Shell.script("cd /tmp && \(killScript())")
        try? await RigDoor().audit("all", ok: result.ok, action: "device.stop")
        guard result.ok else { throw Shell.Failure("Not everything stopped. \(Shell.lastLine(result.err))") }
    }

    private static func unpair(_ names: [String]) -> String {
        "cd /tmp && \(RigTrust.asMobileRig) sh -c \(Shell.quoted(unpairScript(RigTrust.rigHome, names: names)))"
    }

    /// The Macs named by the keys pairing added: one that paired and never got a certificate is only here.
    static func named(in authorizedKeys: String) -> [String] {
        let mark = "mobilerig-"
        return authorizedKeys.split(separator: "\n").compactMap { line in
            let words = line.split(whereSeparator: \.isWhitespace)
            return words.count > 2 && words[2].hasPrefix(mark) ? String(words[2].dropFirst(mark.count)) : nil
        }.filter(Pairing.isCallsign)
    }

    /// On the rig: every paired Mac is removed, and can no longer log in with the key pairing added.
    public static func rig(home: URL = .homeDirectory) async throws {
        // Before the build user exists, no Mac can have a certificate.
        let hasUser = try await Shell.script("id _mobilerig >/dev/null 2>&1").ok
        var certificates: [String] = []
        if hasUser {
            // Not `pairedMacs()`: a list that can't be read must not pass for an empty one.
            let folder = "\(RigTrust.rigHome)/peers"
            let list = try await Shell.script("cd /tmp && \(RigTrust.asMobileRig) sh -c \(Shell.quoted("[ ! -d \(folder) ] || ls \(folder)"))")
            guard list.ok else { throw Shell.Failure("The paired Macs could not be listed. \(Shell.lastLine(list.err))") }
            certificates = list.out.split(separator: "\n").filter { $0.hasSuffix(".crt") }.map { String($0.dropLast(4)) }.filter(Pairing.isCallsign)
        }
        let keys = (try? String(contentsOf: home.appending(path: ".ssh/authorized_keys"), encoding: .utf8)) ?? ""
        let names = Set(certificates + named(in: keys)).sorted()
        // Even with nothing to remove: an earlier try may have stopped short of this.
        if hasUser {
            if !names.isEmpty {
                let removed = try await Shell.script(unpair(names))
                guard removed.ok else { throw Shell.Failure("The paired Macs could not be removed. \(Shell.lastLine(removed.err))") }
            }
            let settled = try await Shell.script(settleScript())
            guard settled.ok else { throw Shell.Failure("The reset did not finish. \(Shell.lastLine(settled.err))") }
        }
        let dropped = try await Shell.script(dropKeys(from: "\"$HOME/.ssh/authorized_keys\""))
        guard dropped.ok else { throw Shell.Failure("The Macs' keys could not be removed. \(Shell.lastLine(dropped.err))") }
        if !hasUser { for name in names { try await RigDoor().audit(name, ok: true, action: "unpair") } }
        RigSetup.forgetConfirmation()
    }

    /// On the Mac: takes this Mac off the rig. Its SSH key goes last, since that ends the way in.
    /// - Returns: false when this Mac can still log in, with a key pairing did not add.
    public static func leave(_ rig: String, trust: RigTrust = RigTrust()) async throws -> Bool {
        guard let name = trust.callsign else { return true }
        // Every key this Mac holds: the one SSH would pick today need not be the one pairing added.
        let drop = dropKeys(try await trust.publicKeys(for: rig), from: "\"$HOME/.ssh/authorized_keys\"")
        // A rig that never got its build user holds no certificate, only the key.
        let line = Shell.quoted(RigDoor.auditLine("unpair", name, ok: true))
        let noUser = "( umask 077; mkdir -p \"$HOME/.mobilerig\" && printf '%s\\n' \(line) >> \"$HOME/.mobilerig/pair-audit.log\" )"
        let unpaired = "if id _mobilerig >/dev/null 2>&1; then \(unpair([name])) && \(settleScript()); else \(noUser); fi"
        let result = try await Shell.ssh(rig, "{ \(unpaired); } && { \(drop); }")
        guard result.ok else { throw Shell.Failure("\(rig) did not finish. \(Shell.lastLine(result.err))") }
        // Asked for real, on a connection of its own.
        let login = ["-T", "-o", "BatchMode=yes", "-o", "ConnectTimeout=5", "-o", "ControlPath=none", rig, "true"]
        return try await !Shell.run("/usr/bin/ssh", login).ok
    }

    /// On the Mac: forgets the rig it left. This Mac keeps its name and its keys.
    public static func forget(_ rig: String, home: URL = .homeDirectory) {
        let folder = home.appending(path: ".mobilerig/rigs")
        for file in (try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? [] where file.hasPrefix(rig + ".") {
            try? FileManager.default.removeItem(at: folder.appending(path: file))
        }
    }
}
