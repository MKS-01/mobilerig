import Foundation
import MobileRigStream

/// What the rig says about itself in its own window. It holds no key to ask its server, so it looks for itself.
public struct HostStats: Sendable, Equatable {
    public struct Device: Sendable, Equatable, Identifiable {
        public let name: String
        /// Nil when it can't be told apart from the rest, as with a simulator's many processes.
        public let bytes: Int?
        public var id: String { name }
    }

    public let memory: RigActivity.Memory?
    /// Busy share of all cores, 0 to 1.
    public let load: Double
    public let devices: [Device]

    /// As server/Sources/Server/Host/Host.swift splits it, so the rig and the Mac show the same number.
    static func memory(vmStat: String, pressure: String, total: Int) -> RigActivity.Memory? {
        guard let size = vmStat.firstMatch(of: /page size of (\d+) bytes/).flatMap({ Int($0.1) }) else { return nil }
        var pages: [String: Int] = [:]
        for line in vmStat.split(separator: "\n") {
            guard let match = String(line).wholeMatch(of: /(.+?):\s+(\d+)\./) else { continue }
            pages[String(match.1)] = Int(match.2)
        }
        func bytes(_ name: String) -> Int { (pages[name] ?? 0) * size }
        let level: RigActivity.Memory.Pressure = switch pressure.trimmingCharacters(in: .whitespacesAndNewlines) {
        case "4": .critical
        case "2": .warn
        default: .normal
        }
        return .init(
            totalBytes: total, pressure: level, appBytes: max(0, bytes("Anonymous pages") - bytes("Pages purgeable")),
            wiredBytes: bytes("Pages wired down"), compressedBytes: bytes("Pages occupied by compressor"))
    }

    /// From `ps -o pid=,command=`: emulators by their AVD, and how many simulators are booted. `footprint` says
    /// what each emulator holds.
    static func devices(_ processes: String, footprints text: String) -> [Device] {
        let memory = footprints(text)
        var emulators: [Device] = [], simulators = 0
        for line in processes.split(separator: "\n") {
            let words = line.split(whereSeparator: \.isWhitespace).map(String.init)
            guard words.count > 1, let pid = Int(words[0]) else { continue }
            let program = words[1].split(separator: "/").last.map(String.init) ?? ""
            if program.hasPrefix("qemu-system"), let flag = words.firstIndex(of: "-avd"), flag + 1 < words.count {
                emulators.append(.init(name: words[flag + 1].replacing("_", with: " "), bytes: memory[pid]))
            } else if program == "launchd_sim" {
                simulators += 1
            }
        }
        let booted = simulators == 0 ? [] : [Device(name: simulators == 1 ? "1 iOS simulator" : "\(simulators) iOS simulators", bytes: nil)]
        return emulators.sorted { $0.name < $1.name } + booted
    }

    /// From `footprint -f bytes`, as server/Sources/Server/Host/Host.swift reads it: "name [495]: 64-bit    Footprint: 2770769320 B (…)".
    private static func footprints(_ text: String) -> [Int: Int] {
        text.matches(of: /\[(\d+)\]:.*Footprint: (\d+) B/).reduce(into: [:]) { out, match in
            if let pid = Int(match.1), let bytes = Int(match.2) { out[pid] = bytes }
        }
    }

    /// `isReady`: the owner may act as `_mobilerig`. Before that sudo refuses, and every refusal goes into the system's log.
    public static func now(isReady: Bool) async -> HostStats {
        async let vmStat = Shell.run("/usr/bin/vm_stat", [])
        async let pressure = Shell.run("/usr/sbin/sysctl", ["-n", "kern.memorystatus_vm_pressure_level"])
        async let processes = Shell.run("/bin/ps", ["-axww", "-o", "pid=,command="])
        let running = (try? await processes.out) ?? ""
        let emulators = running.split(separator: "\n").filter { $0.contains("qemu-system") }.compactMap { $0.split(separator: " ").first }
        // Another user's process, so it is asked as that user; `ps` would show some 2 GiB too much.
        let sizes = emulators.isEmpty || !isReady ? "" : (try? await Shell.script(
            "cd /tmp && \(RigTrust.asMobileRig) /usr/bin/footprint -f bytes --noCategories "
                + emulators.map { "-p \($0)" }.joined(separator: " ")).out) ?? ""
        var loads = [Double](repeating: 0, count: 1)
        getloadavg(&loads, 1)
        return HostStats(
            memory: memory(
                vmStat: (try? await vmStat.out) ?? "", pressure: (try? await pressure.out) ?? "",
                total: Int(ProcessInfo.processInfo.physicalMemory)),
            load: min(1, max(0, loads[0] / Double(max(1, ProcessInfo.processInfo.activeProcessorCount)))),
            devices: devices(running, footprints: sizes))
    }
}
