import Foundation
import LabStream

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
    /// Macs that have a connection to the server now.
    public let connected: Int

    /// As server/packages/devices/src/host.ts splits it, so the rig and the Mac show the same number.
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

    /// From `ps -o rss=,command=`: emulators by their AVD, and how many simulators are booted.
    static func devices(_ processes: String) -> [Device] {
        var emulators: [Device] = [], simulators = 0
        for line in processes.split(separator: "\n") {
            let words = line.split(whereSeparator: \.isWhitespace).map(String.init)
            guard words.count > 1, let kilobytes = Int(words[0]) else { continue }
            let program = words[1].split(separator: "/").last.map(String.init) ?? ""
            if program.hasPrefix("qemu-system"), let flag = words.firstIndex(of: "-avd"), flag + 1 < words.count {
                emulators.append(.init(name: words[flag + 1].replacing("_", with: " "), bytes: kilobytes * 1024))
            } else if program == "launchd_sim" {
                simulators += 1
            }
        }
        let booted = simulators == 0 ? [] : [Device(name: simulators == 1 ? "1 iOS simulator" : "\(simulators) iOS simulators", bytes: nil)]
        return emulators.sorted { $0.name < $1.name } + booted
    }

    /// From `netstat -an`: the addresses with a connection to the server's port.
    static func connected(_ netstat: String, port: UInt16) -> Int {
        var from: Set<Substring> = []
        for line in netstat.split(separator: "\n") {
            let words = line.split(whereSeparator: \.isWhitespace)
            guard words.count > 5, words[5] == "ESTABLISHED", words[3].hasSuffix(".\(port)"),
                let dot = words[4].lastIndex(of: "."), let own = words[3].lastIndex(of: ".") else { continue }
            // The rig asking itself whether its server is up is no Mac.
            if words[4][..<dot] != words[3][..<own] { from.insert(words[4][..<dot]) }
        }
        return from.count
    }

    public static func now() async -> HostStats {
        async let vmStat = Shell.run("/usr/bin/vm_stat", [])
        async let pressure = Shell.run("/usr/sbin/sysctl", ["-n", "kern.memorystatus_vm_pressure_level"])
        async let processes = Shell.run("/bin/ps", ["-axww", "-o", "rss=,command="])
        async let netstat = Shell.run("/usr/sbin/netstat", ["-an", "-p", "tcp"])
        var loads = [Double](repeating: 0, count: 1)
        getloadavg(&loads, 1)
        return HostStats(
            memory: memory(
                vmStat: (try? await vmStat.out) ?? "", pressure: (try? await pressure.out) ?? "",
                total: Int(ProcessInfo.processInfo.physicalMemory)),
            load: min(1, max(0, loads[0] / Double(max(1, ProcessInfo.processInfo.activeProcessorCount)))),
            devices: devices((try? await processes.out) ?? ""),
            connected: connected((try? await netstat.out) ?? "", port: RigSetup.port))
    }
}
