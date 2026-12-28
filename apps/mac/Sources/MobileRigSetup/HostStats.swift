import Foundation
import MobileRigShared
import MobileRigShell
import MobileRigStream

/// What the rig says about itself in its own window. It holds no key to ask its server, so it looks for itself.
public struct HostStats: Sendable, Equatable {
    public struct Device: Sendable, Equatable, Identifiable {
        public let name: String
        public let platform: RigDevice.Platform
        /// Nil when it can't be told apart from the rest, as with a simulator's many processes.
        public let bytes: Int?
        /// Of one core. Nil as above.
        public let cpuPct: Double?
        public var id: String { name }
    }

    public let memory: RigActivity.Memory?
    /// Nil without macmon, or when it was not asked.
    public let hardware: RigActivity.Hardware?
    public let devices: [Device]

    /// Asked of the kernel and split as server/Sources/Server/Host/Host.swift does, so the rig and the Mac show the same number.
    static func memory() -> RigActivity.Memory? {
        var stats = vm_statistics64()
        var count = mach_msg_type_number_t(MemoryLayout<vm_statistics64>.size / MemoryLayout<integer_t>.size)
        let host = mach_host_self()
        defer { mach_port_deallocate(mach_task_self_, host) }
        let result = withUnsafeMutablePointer(to: &stats) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) { host_statistics64(host, HOST_VM_INFO64, $0, &count) }
        }
        guard result == KERN_SUCCESS else { return nil }
        let page = Int(getpagesize())
        var level: Int32 = 1, size = MemoryLayout<Int32>.size
        sysctlbyname("kern.memorystatus_vm_pressure_level", &level, &size, nil, 0)
        var swap = xsw_usage(), swapSize = MemoryLayout<xsw_usage>.size
        sysctlbyname("vm.swapusage", &swap, &swapSize, nil, 0)
        return .init(
            totalBytes: Int(ProcessInfo.processInfo.physicalMemory), pressure: level == 4 ? .critical : level == 2 ? .warn : .normal,
            appBytes: max(0, Int(stats.internal_page_count) - Int(stats.purgeable_count)) * page,
            wiredBytes: Int(stats.wire_count) * page, compressedBytes: Int(stats.compressor_page_count) * page,
            swapUsedBytes: Int(swap.xsu_used))
    }

    /// From `ps -o pid=,pcpu=,command=`: emulators by their AVD, and how many simulators are booted. `footprint` says
    /// what each emulator holds.
    static func devices(_ processes: String, footprints text: String) -> [Device] {
        let memory = footprints(text)
        var emulators: [Device] = [], simulators = 0
        for line in processes.split(separator: "\n") {
            let words = line.split(whereSeparator: \.isWhitespace).map(String.init)
            guard words.count > 2, let pid = Int(words[0]) else { continue }
            let program = words[2].split(separator: "/").last.map(String.init) ?? ""
            if program.hasPrefix("qemu-system"), let flag = words.firstIndex(of: "-avd"), flag + 1 < words.count {
                emulators.append(.init(name: words[flag + 1].replacing("_", with: " "), platform: .android, bytes: memory[pid], cpuPct: Double(words[1])))
            } else if program == "launchd_sim" {
                simulators += 1
            }
        }
        let booted = simulators == 0 ? [] : [Device(name: simulators == 1 ? "1 iOS simulator" : "\(simulators) iOS simulators", platform: .ios, bytes: nil, cpuPct: nil)]
        return emulators.sorted { $0.name < $1.name } + booted
    }

    /// From `footprint -f bytes`, as server/Sources/Server/Host/Host.swift reads it: "name [495]: 64-bit    Footprint: 2770769320 B (…)".
    private static func footprints(_ text: String) -> [Int: Int] {
        text.matches(of: /\[(\d+)\]:.*Footprint: (\d+) B/).reduce(into: [:]) { out, match in
            if let pid = Int(match.1), let bytes = Int(match.2) { out[pid] = bytes }
        }
    }

    /// `isReady`: the owner may act as `_mobilerig`. Before that sudo refuses, and every refusal goes into the system's log.
    public static func now(isReady: Bool, withHardware: Bool) async -> HostStats {
        async let hardware = withHardware ? hardware() : nil
        let running = (try? await Shell.run("/bin/ps", ["-axww", "-o", "pid=,pcpu=,command="]).out) ?? ""
        let emulators = running.split(separator: "\n").filter { $0.contains("qemu-system") }.compactMap { $0.split(separator: " ").first }
        // Another user's process, so it is asked as that user; `ps` would show some 2 GiB too much.
        let sizes = emulators.isEmpty || !isReady ? "" : (try? await Shell.script(
            "cd /tmp && \(RigTrust.asMobileRig) /usr/bin/footprint -f bytes --noCategories "
                + emulators.map { "-p \($0)" }.joined(separator: " ")).out) ?? ""
        return HostStats(memory: memory(), hardware: await hardware, devices: devices(running, footprints: sizes))
    }

    /// One sample, taken over half a second, so nothing runs between two looks.
    private static func hardware() async -> RigActivity.Hardware? {
        guard FileManager.default.isExecutableFile(atPath: Macmon.path),
            let line = try? await Shell.run(Macmon.path, ["pipe", "--soc-info", "-s", "1", "-i", "500"]).out
        else { return nil }
        return Macmon(line: line).map(RigActivity.Hardware.init)
    }
}
