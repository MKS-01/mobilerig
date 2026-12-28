// What macmon says of a Mac's processor, graphics, power and heat. The server runs it for the Macs, and the rig's
// app for its own panel, which holds no key to ask its server.
import Foundation

public struct Macmon: Sendable, Equatable {
    public static let path = "/opt/homebrew/bin/macmon"

    /// Cores of one kind.
    public struct Cluster: Sendable, Equatable {
        /// Macmon's letter for the kind: `E`, `P` or `S`. Which two a chip has differs.
        public let label: String
        public let pct: Double
        public let mhz, cores: Int
    }

    public let chip: String
    public let gpuCores: Int?
    public let p, e: Cluster
    public let gpuPct: Double
    public let gpuMhz: Int
    public let cpuW, gpuW, totalW: Double
    public let mediaW: Double?
    public let cpuC, gpuC: Int?
    public let fansRpm: Int?

    /// One line of `macmon pipe --soc-info`, or nil when it is not one.
    public init?(line: String) {
        guard let d = (try? JSONSerialization.jsonObject(with: Data(line.utf8))) as? [String: Any], d["pcpu_usage"] != nil
        else { return nil }
        let soc = d["soc"] as? [String: Any] ?? [:]
        let temp = d["temp"] as? [String: Any] ?? [:]
        let fans = d["fans"] as? [[String: Any]] ?? []
        func number(_ v: Any?) -> Double? { (v as? NSNumber).map(\.doubleValue).flatMap { $0.isFinite ? $0 : nil } }
        func whole(_ v: Any?) -> Int { Int(min(1e9, max(0, number(v) ?? 0)).rounded()) }
        // `usage` is [MHz, share], where the share is less at a low clock. The active one counts time, as
        // Activity Monitor and `ps` do, but an older macmon does not say it.
        func busy(_ name: String) -> (mhz: Int, pct: Double) {
            let both = d["\(name)_usage"] as? [Any] ?? []
            let share = number(d["\(name)_active_ratio"]) ?? (both.count > 1 ? number(both[1]) : nil) ?? 0
            return (whole(both.first), (min(1, max(0, share)) * 1000).rounded() / 10)
        }
        func cluster(_ name: String, _ usual: String) -> Cluster {
            let now = busy(name), label = soc["\(name)_label"] as? String ?? usual
            return Cluster(label: ["E", "P", "S"].contains(label) ? label : usual, pct: now.pct, mhz: now.mhz, cores: whole(soc["\(name)_cores"]))
        }
        func watts(_ v: Any?) -> Double { ((number(v) ?? 0) * 10).rounded() / 10 }
        func degrees(_ v: Any?) -> Int? { number(v).map { whole($0) } }
        chip = String((soc["chip_name"] as? String ?? "Apple silicon").prefix(64))
        gpuCores = number(soc["gpu_cores"]).map { whole($0) }
        (p, e) = (cluster("pcpu", "P"), cluster("ecpu", "E"))
        (gpuMhz, gpuPct) = busy("gpu")
        (cpuW, gpuW, totalW) = (watts(d["cpu_power"]), watts(d["gpu_power"]), watts(d["all_power"] ?? d["sys_power"]))
        mediaW = number(d["media_power"]).map { watts($0) }
        (cpuC, gpuC) = (degrees(temp["cpu_temp_avg"]), degrees(temp["gpu_temp_avg"]))
        fansRpm = fans.map { whole($0["rpm"]) }.max()
    }
}
