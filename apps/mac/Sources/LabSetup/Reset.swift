import Foundation
import LabStream

/// Back to the start: the two Macs forget each other. The tools, the devices and the build user stay.
public enum Reset {
    /// Takes these Macs off the rig: each is written down, then loses its certificate. Run as `_mml`.
    static func unpairScript(_ folder: String, names: [String]) -> String {
        precondition(names.allSatisfy(Pairing.isCallsign))
        let folder = Shell.quoted(folder)
        // The line is written first, but a full disk must not keep a Mac let in.
        return (["umask 077"] + names.map {
            "printf '%s\\n' \(Shell.quoted(RigDoor.auditLine("unpair", $0, ok: true))) >> \(folder)/audit.log; rm -f \(folder)/peers/\($0).crt"
        }).joined(separator: "; ")
    }

    /// Takes out the keys that pairing added, which it marks `mml-`; all of them, or this one only.
    static func dropKeys(_ key: String? = nil, from file: String) -> String {
        let data = key.map { $0.split(separator: " ").dropFirst().first.map(String.init) ?? $0 } ?? ""
        // Written back into the same file, so its mode and owner stay.
        return "f=\(file); if [ -f \"$f\" ]; then awk -v k=\(Shell.quoted(data)) '!($3 ~ /^mml-/ && (k == \"\" || $2 == k))' \"$f\" > \"$f.mml\" && cat \"$f.mml\" > \"$f\"; rm -f \"$f.mml\"; fi"
    }

    /// The server reads its Macs when it starts, so a removed one is refused only once it has started again.
    private static let restart =
        "\(RigTrust.asMml) pkill -f \(Shell.quoted(RigSetup.server)) || true; \(RigTrust.asMml) pkill -f 'apps/daemon/src/index.ts' || true"

    private static func unpair(_ names: [String]) -> String {
        "cd /tmp && \(RigTrust.asMml) sh -c \(Shell.quoted(unpairScript(RigTrust.rigHome, names: names)))"
    }

    /// On the rig: every paired Mac is removed, and can no longer log in with the key pairing added.
    public static func rig() async throws {
        let names = await RigSetup.pairedMacs()
        if !names.isEmpty {
            let result = try await Shell.script("\(unpair(names)) && \(restart)")
            guard result.ok else { throw Shell.Failure("The paired Macs could not be removed. \(Shell.lastLine(result.err))") }
        }
        let keys = try await Shell.script(dropKeys(from: "\"$HOME/.ssh/authorized_keys\""))
        guard keys.ok else { throw Shell.Failure("The Macs' keys could not be removed. \(Shell.lastLine(keys.err))") }
        RigSetup.forgetConfirmation()
    }

    /// On the Mac: takes this Mac off the rig. Its SSH key goes last, since that ends the way in.
    public static func leave(_ rig: String, trust: RigTrust = RigTrust()) async throws {
        guard let name = trust.callsign else { return }
        let key = try await trust.key(for: rig)
        let result = try await Shell.ssh(rig, "\(unpair([name])) && { \(restart); } && { \(dropKeys(key.line, from: "\"$HOME/.ssh/authorized_keys\"")); }")
        guard result.ok else { throw Shell.Failure("\(rig) is not answering. \(Shell.lastLine(result.err))") }
    }

    /// On the Mac: forgets every rig. This Mac keeps its name and its keys.
    public static func forgetRigs(home: URL = .homeDirectory) {
        try? FileManager.default.removeItem(at: home.appending(path: ".mml/rigs"))
    }
}
