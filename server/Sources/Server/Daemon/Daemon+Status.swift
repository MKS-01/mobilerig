// The device list, the rig's memory and what the Mac is told about them.

import Darwin
import Foundation
import MobileRigShared

extension Daemon {
    func deviceList() -> DeviceList {
        // Before the devices: one that is finished in between is then in both, never in neither.
        let adding = additions.list
        let devices = o.devices?.manager.list() ?? []
        // A device that stopped under us is no longer shown.
        for feed in lock.withLock({ Array(feeds.values) }) where !devices.contains(where: { $0.avd == feed.avd && $0.state == .running }) {
            close(feed)
        }
        return DeviceList(
            devices: devices, adding: adding.isEmpty ? nil : adding, active: lock.withLock { lastAvd }, paused: o.paused() ? true : nil)
    }

    /// The rig's memory and how many devices it holds; `avd` sizes the next one, `whole` with all of iOS.
    func capacityNow(for avd: String? = nil, whole: Bool = false) -> (memory: HostMemory?, capacity: Capacity)? {
        guard let manager = o.devices?.manager else { return nil }
        let memory = o.hostMemory()
        let all = manager.memory()
        let running = all.filter(\.running).map { $0.usedBytes ?? expectedBytes($0) }
        let next =
            avd.map { id in expectedBytes(all.first { $0.avd == id }, whole: whole) }
            ?? (running.isEmpty ? expectedBytes(all.first) : running.reduce(0, +) / running.count)
        return (
            memory,
            capacity(
                totalBytes: memory?.totalBytes ?? totalMemoryBytes, runningBytes: running, nextBytes: next,
                pressure: memory?.pressure ?? .normal))
    }

    /// Without `hardware` macmon is left alone, which is work of its own to run.
    func activity(withHardware: Bool = true) -> Activity {
        let group = DispatchGroup()
        var hardware: Hardware?
        var rows: [Workload] = []
        // Threads, not the shared pool: a hung simctl would fill it.
        func aside(_ work: @escaping () -> Void) {
            group.enter()
            Thread.detachNewThread {
                work()
                group.leave()
            }
        }
        if withHardware { aside { [o] in hardware = o.sampler?.latest() } }
        aside { [o] in rows = o.devices?.manager.workloads() ?? [] }
        let now = capacityNow()
        group.wait()

        var workloads = rows.map { row in
            var row = row
            row.stream = lock.withLock { feeds[row.id] }?.streamFigures
            return row
        }
        // Everything that is not a device: macOS, mobilerigd, adb. One row, so no process is named.
        let devicesMemory = rows.reduce(0) { $0 + $1.memBytes }
        let cpuTotal = hardware.map { $0.p.pct * Double($0.p.cores) + $0.e.pct * Double($0.e.cores) }
        let devicesCPU = rows.reduce(0) { $0 + ($1.cpuPct ?? 0) }
        workloads.append(
            Workload(
                id: "system", name: "everything else", kind: .system, state: .running,
                memBytes: now?.memory.map { max(0, $0.usedBytes - devicesMemory) } ?? 0,
                cpuPct: cpuTotal.map { Int(max(0, $0 - Double(devicesCPU)).rounded()) },
                gpuPct: hardware.map { Int($0.gpu.pct.rounded()) }))
        return Activity(
            rig: o.rig, hardware: hardware, memory: now?.memory, capacity: now?.capacity,
            workloads: Array(workloads.prefix(32)), paused: o.paused() ? true : nil)
    }

    func rigStatus() -> RigStatus {
        let names = lock.withLock { macNames }
        let peers = o.trust.peers.enumerated().map { i, certificate in
            let given = i < o.peerNames.count ? o.peerNames[i] : ""
            let name = Name.isCallsign(given) ? given : "peer-\(i + 1)"
            return RigStatus.Peer(name: name, key: Keys.fingerprint(pem: certificate), computer: names[name])
        }
        let memory = o.hostMemory()
        return RigStatus(
            rig: o.rig, version: o.version, key: Keys.fingerprint(pem: o.trust.certificate),
            computer: o.computer.flatMap { $0.isEmpty ? nil : String($0.prefix(64)) },
            uptimeS: Int(Date().timeIntervalSince(started)), source: o.source.cut(to: 32), cpu: cpuBusy(),
            memUsedBytes: memory?.usedBytes ?? 0, memTotalBytes: totalMemoryBytes, memory: memory,
            emulators: o.devices.map { Array($0.manager.memory().prefix(64)) },
            peers: Array(peers.prefix(32)), activity: o.audit?.recent(20) ?? [])
    }
}
