import Foundation
import MobileRigShell

/// What a rig should be told about that setup does not change.
extension RigSetup {
    public enum Xcode: Sendable, Equatable { case missing, unopened, noSimulator, ready }

    private static let developer = "/Applications/Xcode.app/Contents/Developer"

    /// What `mobilerigd` keeps in its folder, for this Mac's screen, which holds no key to ask it.
    public struct Notes: Sendable, Equatable {
        /// The paired Macs, by callsign.
        public var macs: [String] = []
        /// What each paired Mac calls itself, once it has told the server.
        public var names: [String: String] = [:]
        /// Minutes before it shuts down a device nothing is done on; 0 never. The same default as its own.
        public var idleMinutes = 30
        public var server: ServerState?
        public var isPaused = false
        /// It also listens on this Mac's Wi-Fi.
        public var isWireless = false
        public init() {}
    }

    /// All in one go: each `sudo` starts three processes and writes to the system's log, and this is asked every few seconds.
    public static func notes() async -> Notes {
        Self.notes(from: (try? await Shell.script("cd /tmp && \(notesScript())").out) ?? "")
    }

    /// A line for each file: its name, a space, and what is in it.
    static func notesScript(asMobileRig: String = RigTrust.asMobileRig, folder: String = RigTrust.rigHome) -> String {
        let look = #"cd "$0" || exit 1; for f in peers/*.crt names.json idle-minutes state.json paused wireless; do "#
            + #"[ -e "$f" ] || continue; case $f in peers/*) echo "$f" ;; *) printf '%s %s\n' "$f" "$(<"$f")" ;; esac; done"#
        return "\(asMobileRig) /bin/bash -c \(Shell.quoted(look)) \(Shell.quoted(folder))"
    }

    static func notes(from text: String) -> Notes {
        var notes = Notes()
        for line in text.split(separator: "\n") {
            let parts = line.split(separator: " ", maxSplits: 1).map(String.init)
            let said = Data((parts.count > 1 ? parts[1] : "").utf8)
            switch parts[0] {
            case "names.json": notes.names = (try? JSONDecoder().decode([String: String].self, from: said)) ?? [:]
            case "idle-minutes": notes.idleMinutes = Int(String(decoding: said, as: UTF8.self)) ?? 30
            case "state.json": notes.server = try? JSONDecoder().decode(ServerState.self, from: said)
            case "paused": notes.isPaused = true
            case "wireless": notes.isWireless = true
            case let file where file.hasPrefix("peers/"):
                let mac = String(file.dropFirst("peers/".count).dropLast(".crt".count))
                if Pairing.isCallsign(mac) { notes.macs.append(mac) }
            default: break
            }
        }
        return notes
    }

    public static func setIdleMinutes(_ minutes: Int) async throws {
        let write = Shell.quoted("umask 077; echo \(minutes) > \(RigTrust.rigHome)/idle-minutes")
        let result = try await Shell.script("cd /tmp && \(RigTrust.asMobileRig) sh -c \(write)")
        guard result.ok else { throw Shell.Failure("The time could not be saved. \(Shell.lastLine(result.err))") }
    }

    /// What the server writes down as it changes.
    public struct ServerState: Decodable, Sendable, Equatable {
        /// The Macs connected now, by callsign.
        public var linked: [String] = []
        public var building = false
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
}
