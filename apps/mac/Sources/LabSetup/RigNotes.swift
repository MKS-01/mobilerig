import Foundation

/// What a rig should be told about that setup does not change.
extension RigSetup {
    public enum Xcode: Sendable, Equatable { case missing, unopened, noSimulator, ready }

    private static let developer = "/Applications/Xcode.app/Contents/Developer"

    public static func isFileVaultOn() async -> Bool {
        (try? await Shell.run("/usr/bin/fdesetup", ["status"]).out.contains("FileVault is On")) ?? false
    }

    /// Named outright: xcode-select may point at the command line tools.
    public static func xcodeNow() async -> Xcode {
        guard FileManager.default.fileExists(atPath: developer) else { return .missing }
        let set = "DEVELOPER_DIR=\(developer)"
        let opened = "\(set) /usr/bin/xcodebuild -license check && \(set) /usr/bin/xcodebuild -checkFirstLaunchStatus"
        guard (try? await Shell.script(opened).ok) == true else { return .unopened }
        let runtimes = (try? await Shell.script("\(set) /usr/bin/xcrun simctl list runtimes").out) ?? ""
        return runtimes.split(separator: "\n").contains { $0.hasPrefix("iOS ") } ? .ready : .noSimulator
    }

    /// A server started by hand may listen on the local network too. The one launchd runs does not.
    static func servesNetwork(certificate names: String, commands: String) -> Bool {
        let beyond = names.split(separator: ",").contains { $0.hasPrefix("IP:") && $0.dropFirst(3) != Bridge.rigAddress }
        return beyond || commands.split(separator: "\n").contains { $0.contains("apps/daemon/src/index.ts") && $0.contains(" --lan") }
    }

    public static func servesNetworkNow() async -> Bool {
        let commands = (try? await Shell.run("/bin/ps", ["-axww", "-o", "command="]).out) ?? ""
        // Only where the build user is there already: a refused sudo goes into the system's log.
        let names = (try? await Shell.script("id -u _mml >/dev/null && \(RigTrust.asMml) cat \(RigTrust.rigHome)/identity.san").out) ?? ""
        return servesNetwork(certificate: names.trimmingCharacters(in: .whitespacesAndNewlines), commands: commands)
    }
}
