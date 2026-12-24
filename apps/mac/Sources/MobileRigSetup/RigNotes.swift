import Foundation

/// What a rig should be told about that setup does not change.
extension RigSetup {
    public enum Xcode: Sendable, Equatable { case missing, unopened, noSimulator, ready }

    private static let developer = "/Applications/Xcode.app/Contents/Developer"

    /// Minutes before `mobilerigd` shuts down a device nothing is done on; 0 never. The same default as its own.
    public static func idleMinutes() async -> Int {
        let chosen = try? await Shell.script("cd /tmp && \(RigTrust.asMobileRig) cat \(RigTrust.rigHome)/idle-minutes").out
        return chosen.flatMap { Int($0.trimmingCharacters(in: .whitespacesAndNewlines)) } ?? 30
    }

    public static func setIdleMinutes(_ minutes: Int) async throws {
        let write = Shell.quoted("umask 077; echo \(minutes) > \(RigTrust.rigHome)/idle-minutes")
        let result = try await Shell.script("cd /tmp && \(RigTrust.asMobileRig) sh -c \(write)")
        guard result.ok else { throw Shell.Failure("The time could not be saved. \(Shell.lastLine(result.err))") }
    }

    /// What the server writes down for this Mac's screen, which holds no key to ask it.
    public struct ServerState: Decodable, Sendable, Equatable {
        /// The Macs connected now, by callsign.
        public var linked: [String] = []
        public var building = false
    }

    public static func serverState() async -> ServerState? {
        let text = try? await Shell.script("cd /tmp && \(RigTrust.asMobileRig) cat \(RigTrust.rigHome)/state.json").out
        return text.flatMap { try? JSONDecoder().decode(ServerState.self, from: Data($0.utf8)) }
    }

    /// `mobilerigd` looks for this file: while it is there, nothing runs and nothing new is taken.
    static func pauseScript(_ paused: Bool, asMobileRig: String = RigTrust.asMobileRig, folder: String = RigTrust.rigHome) -> String {
        "\(asMobileRig) \(paused ? "touch" : "rm -f") \(Shell.quoted("\(folder)/paused"))"
    }

    public static func isPaused() async -> Bool {
        let there = "cd /tmp && \(RigTrust.asMobileRig) test -e \(RigTrust.rigHome)/paused"
        return (try? await Shell.script(there).ok) == true
    }

    public static func setPaused(_ paused: Bool) async throws {
        let result = try await Shell.script("cd /tmp && \(pauseScript(paused))")
        try? await RigDoor().audit("all", ok: result.ok, action: paused ? "rig.pause" : "rig.resume")
        guard result.ok else { throw Shell.Failure("The rig could not be \(paused ? "paused" : "resumed"). \(Shell.lastLine(result.err))") }
    }

    /// `mobilerigd` looks for this file too: only while it is there does it listen on Wi-Fi.
    static func wirelessScript(_ on: Bool, asMobileRig: String = RigTrust.asMobileRig, folder: String = RigTrust.rigHome) -> String {
        "\(asMobileRig) \(on ? "touch" : "rm -f") \(Shell.quoted("\(folder)/wireless"))"
    }

    public static func isWireless() async -> Bool {
        (try? await Shell.script("cd /tmp && \(RigTrust.asMobileRig) test -e \(RigTrust.rigHome)/wireless").ok) == true
    }

    public static func setWireless(_ on: Bool) async throws {
        let result = try await Shell.script("cd /tmp && \(wirelessScript(on))")
        try? await RigDoor().audit("all", ok: result.ok, action: on ? "wireless.on" : "wireless.off")
        guard result.ok else { throw Shell.Failure("Wireless could not be turned \(on ? "on" : "off"). \(Shell.lastLine(result.err))") }
    }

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
        let names = (try? await Shell.script("id -u _mobilerig >/dev/null && \(RigTrust.asMobileRig) cat \(RigTrust.rigHome)/identity.san").out) ?? ""
        return servesNetwork(certificate: names.trimmingCharacters(in: .whitespacesAndNewlines), commands: commands)
    }
}
