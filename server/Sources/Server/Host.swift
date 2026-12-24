// What this Mac has and what runs on it: memory, processes, hardware, and how many devices fit.
import Darwin
import Foundation

// MARK: Capacity

private let gib = 1024 * 1024 * 1024

enum Sizes {
    // Assumed until measured on the rig; the sum is in docs/PLAN.md. Memory pressure, read
    // separately, overrides these whenever the kernel disagrees.
    static let baseline = 4 * gib  // macOS and mobilerigd at idle
    static let overhead = 1_395_864_371  // 1.3 GiB: QEMU, GPU buffers, encoder, on top of AVD RAM
    static let reserve = 8 * gib  // what a Gradle build needs beside the devices
}

/// What one more emulator is expected to take: its AVD RAM plus the overhead.
func footprint(_ avdRamBytes: Int?) -> Int { (avdRamBytes ?? 4 * gib) + Sizes.overhead }

/// The same for any device: what it took when last measured, if it says so.
func expectedBytes(_ memory: DeviceMemory?, whole: Bool = false) -> Int {
    (whole ? memory?.wholeBytes : nil) ?? memory?.expectedBytes ?? footprint(memory?.configuredBytes)
}

/// How many devices the rig holds. Comfortable leaves a build's reserve free; max leaves none.
/// Footprints are summed, not counted, so a foldable takes more than a phone.
func capacity(totalBytes: Int, runningBytes: [Int], nextBytes: Int, pressure: HostMemory.Pressure) -> Capacity {
    let used = runningBytes.reduce(0, +)
    let running = runningBytes.count
    let budget = Swift.max(0, totalBytes - Sizes.baseline)
    let next = Swift.max(1, nextBytes)
    func room(_ free: Int) -> Int { Swift.max(0, running + Int((Double(free) / Double(next)).rounded(.down))) }
    var most = room(budget - used)
    var comfortable = Swift.min(most, room(budget - Sizes.reserve - used))
    // The kernel's word beats the estimate.
    if pressure != .normal { comfortable = Swift.min(comfortable, running) }
    if pressure == .critical { most = Swift.min(most, running) }
    return Capacity(
        running: running, comfortable: comfortable, max: most, footprintBytes: next, baselineBytes: Sizes.baseline,
        reserveBytes: Sizes.reserve, devicesBytes: used, totalBytes: totalBytes)
}

/// What booting one more device should do: go ahead, ask first, or refuse.
enum BootGuard { case ok, warn, refuse }

func bootGuard(_ c: Capacity) -> BootGuard {
    if c.running >= c.max { return .refuse }
    return c.running >= c.comfortable ? .warn : .ok
}

// MARK: Memory

private func sysctlValue<T: BitwiseCopyable>(_ name: String, _ zero: T) -> T {
    var value = zero
    var size = MemoryLayout<T>.size
    return sysctlbyname(name, &value, &size, nil, 0) == 0 ? value : zero
}

let totalMemoryBytes = Int(ProcessInfo.processInfo.physicalMemory)

/// This Mac's memory as Activity Monitor splits it: app = anonymous − purgeable, cached =
/// file-backed + purgeable. Asked of the kernel directly, with no tool to start.
public func readHostMemory() -> HostMemory? {
    var stats = vm_statistics64()
    var count = mach_msg_type_number_t(MemoryLayout<vm_statistics64>.size / MemoryLayout<integer_t>.size)
    let result = withUnsafeMutablePointer(to: &stats) {
        $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
            host_statistics64(mach_host_self(), HOST_VM_INFO64, $0, &count)
        }
    }
    guard result == KERN_SUCCESS else { return nil }
    let page = Int(sysctlValue("hw.pagesize", Int(16384)))
    let purgeable = Int(stats.purgeable_count) * page
    let swap = sysctlValue("vm.swapusage", xsw_usage())
    let level = sysctlValue("kern.memorystatus_vm_pressure_level", Int32(1))
    return HostMemory(
        totalBytes: totalMemoryBytes,
        appBytes: max(0, Int(stats.internal_page_count) * page - purgeable),
        wiredBytes: Int(stats.wire_count) * page,
        compressedBytes: Int(stats.compressor_page_count) * page,
        cachedBytes: Int(stats.external_page_count) * page + purgeable,
        swapUsedBytes: Int(swap.xsu_used),
        pressure: level == 4 ? .critical : level == 2 ? .warn : .normal)
}

/// The share of all cores that is busy, from the 1-minute load average.
func cpuBusy() -> Double {
    var load = [Double](repeating: 0, count: 3)
    guard getloadavg(&load, 3) > 0 else { return 0 }
    return min(1, max(0, load[0] / Double(max(1, ProcessInfo.processInfo.activeProcessorCount))))
}

// MARK: Processes

struct ProcessStat {
    /// What it really holds; nil when that can't be read.
    var memBytes: Int?
    /// Percent of one core.
    var cpuPct: Double
    var upS: Int?
}

/// ps's elapsed time, [[dd-]hh:]mm:ss, in seconds.
func parseEtime(_ text: String) -> Int? {
    guard let m = text.wholeMatch(of: #/(?:(\d+)-)?(?:(\d+):)?(\d+):(\d+)/#) else { return nil }
    let parts = [m.1, m.2, m.3, m.4].map { $0.flatMap { Int($0) } ?? 0 }
    return parts[0] * 86400 + parts[1] * 3600 + parts[2] * 60 + parts[3]
}

/// `footprint -f bytes`, one header for each process: "name [495]: 64-bit    Footprint: 2770769320 B (…)".
/// Only this tool is right about an emulator: ps and the kernel's own counter have Android's RAM in twice (docs/PLAN.md).
func parseFootprints(_ text: String) -> [pid_t: Int] {
    var out: [pid_t: Int] = [:]
    for m in text.matches(of: #/\[(\d+)\]:.*Footprint: (\d+) B/#) {
        if let pid = pid_t(m.1), let bytes = Int(m.2) { out[pid] = bytes }
    }
    return out
}

/// Memory, CPU and uptime of each pid; pids that are gone are left out.
func processStats(_ pids: [pid_t]) -> [pid_t: ProcessStat] {
    let live = pids.filter { $0 > 0 }
    guard !live.isEmpty else { return [:] }
    let text = Child.run(["/bin/ps", "-o", "pid=,pcpu=,etime=", "-p", live.map(String.init).joined(separator: ",")]).text
    let asked = live.flatMap { ["-p", String($0)] }
    let memory = parseFootprints(Child.run(["/usr/bin/footprint", "-f", "bytes", "--noCategories"] + asked, timeout: 10).text)
    var stats: [pid_t: ProcessStat] = [:]
    for line in text.split(separator: "\n") {
        let fields = line.split(whereSeparator: \.isWhitespace).map(String.init)
        guard fields.count >= 3, let pid = pid_t(fields[0]) else { continue }
        stats[pid] = ProcessStat(memBytes: memory[pid], cpuPct: Double(fields[1]) ?? 0, upS: parseEtime(fields[2]))
    }
    return stats
}

/// This Mac's name in System Settings, for a paired Mac's screen only.
public func computerName() -> String {
    Child.run(["/usr/sbin/scutil", "--get", "ComputerName"]).text.trimmingCharacters(in: .whitespacesAndNewlines)
}

/// Gradle's daemons outlive a build and are outside its process group.
public func endGradleDaemons() {
    _ = Child.run(["/usr/bin/pkill", "-9", "-u", "_mobilerig", "-f", "GradleDaemon|KotlinCompileDaemon"])
}

/// Where this very program is, to start it again as `sim`.
public func ownPath() -> String {
    Bundle.main.executableURL?.path ?? CommandLine.arguments[0]
}

// MARK: Hardware

/// One line of `macmon pipe --soc-info`, or nil when it is not one.
func parseMacmon(_ line: String) -> Hardware? {
    guard let d = (try? JSONSerialization.jsonObject(with: Data(line.utf8))) as? [String: Any], d["pcpu_usage"] != nil
    else { return nil }
    let soc = d["soc"] as? [String: Any] ?? [:]
    let temp = d["temp"] as? [String: Any] ?? [:]
    let fans = d["fans"] as? [[String: Any]] ?? []
    func number(_ v: Any?) -> Double? { (v as? NSNumber).map(\.doubleValue).flatMap { $0.isFinite ? $0 : nil } }
    // [MHz, busy fraction]
    func pair(_ v: Any?) -> (mhz: Int, pct: Double) {
        let both = v as? [Any] ?? []
        guard both.count >= 2 else { return (0, 0) }
        return (Int((number(both[0]) ?? 0).rounded()), ((number(both[1]) ?? 0) * 1000).rounded() / 10)
    }
    func watts(_ v: Any?) -> Double { ((number(v) ?? 0) * 10).rounded() / 10 }
    func degrees(_ v: Any?) -> Int? { number(v).map { Int($0.rounded()) } }
    let p = pair(d["pcpu_usage"]), e = pair(d["ecpu_usage"]), gpu = pair(d["gpu_usage"])
    return Hardware(
        chip: (soc["chip_name"] as? String)?.cut(to: 64) ?? "Apple silicon",
        gpuCores: number(soc["gpu_cores"]).map { Int($0) },
        p: .init(pct: p.pct, mhz: p.mhz, cores: Int(number(soc["pcpu_cores"]) ?? 0)),
        e: .init(pct: e.pct, mhz: e.mhz, cores: Int(number(soc["ecpu_cores"]) ?? 0)),
        gpu: .init(pct: gpu.pct, mhz: gpu.mhz),
        power: .init(
            cpuW: watts(d["cpu_power"]), gpuW: watts(d["gpu_power"]),
            mediaW: number(d["media_power"]).map { watts($0) }, totalW: watts(d["all_power"] ?? d["sys_power"])),
        tempC: .init(cpu: degrees(temp["cpu_temp_avg"]), gpu: degrees(temp["gpu_temp_avg"])),
        fansRpm: fans.isEmpty ? nil : Int((fans.map { number($0["rpm"]) ?? 0 }.max() ?? 0).rounded()))
}

public protocol Sampler: Sendable {
    /// The newest sample; starts sampling if it is not running. Nil if it never answers.
    func latest() -> Hardware?
}

/// Keeps macmon running only while someone asks: with no question for six seconds it is stopped, so
/// a rig nobody is watching samples nothing.
public final class MacmonSampler: Sampler, @unchecked Sendable {
    private let path: String
    private let lock = NSLock()
    private var child: Child?
    private var last: Hardware?
    private var asked = Date()

    public init(_ path: String) { self.path = path }

    public func latest() -> Hardware? {
        lock.withLock {
            asked = Date()
            if child == nil { start() }
        }
        for _ in 0..<30 {
            let (sample, running) = lock.withLock { (last, child != nil) }
            if sample != nil || !running { return sample }
            Thread.sleep(forTimeInterval: 0.1)
        }
        return nil
    }

    /// With the lock held. Not installed means no sample, and no more noise about it.
    private func start() {
        guard FileManager.default.isExecutableFile(atPath: path),
            let started = try? Child([path, "pipe", "--soc-info", "-i", "1000"], output: .pipe)
        else { return }
        child = started
        var lines = Lines()
        started.stream { [weak self] piece in
            guard let self else {
                started.signalGroup(SIGKILL)
                return
            }
            lines.push(piece) { line in
                if let sample = parseMacmon(line) { self.lock.withLock { self.last = sample } }
            }
            if self.lock.withLock({ Date().timeIntervalSince(self.asked) > 6 }) { started.signalGroup(SIGKILL) }
        } end: { [weak self] in
            // Ended on its own or stopped for being unwatched; the next question starts it again.
            guard let self else { return }
            self.lock.withLock { (self.child, self.last) = (nil, nil) }
        }
    }
}
