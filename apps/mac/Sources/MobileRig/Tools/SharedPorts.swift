import Foundation
import MobileRigShared
import MobileRigStream
import Observation

/// The dev servers of this Mac's that devices may use as their own localhost: the spare Mac's, and this Mac's Android ones.
@Observable
final class SharedPorts {
    enum State: Equatable {
        case waiting, open
        case problem(String)
    }

    private(set) var ports = Set(UserDefaults.standard.array(forKey: "sharedPorts") as? [Int] ?? []).filter { canShare($0) }
    private var onSpare: [Int: State] = [:]
    private var onThis: [Int: State] = [:]
    @ObservationIgnored private var tasks: [Int: [Task<Void, Never>]] = [:]
    @ObservationIgnored private let spare: RigModel
    @ObservationIgnored private let here: RigModel

    init(spare: RigModel, here: RigModel) { (self.spare, self.here) = (spare, here) }

    /// The rig refuses the rest, being the system's or its own (Tunnels.port in the server).
    static func canShare(_ port: Int) -> Bool {
        Endpoints.Port.devServer.contains(port) && !Endpoints.Port.reserved.contains { $0.contains(port) }
    }

    func start() { for port in ports { keep(port) } }

    func share(_ port: Int, _ isOn: Bool) {
        guard Self.canShare(port), isOn != ports.contains(port) else { return }
        if isOn { ports.insert(port) } else { ports.remove(port) }
        UserDefaults.standard.set(ports.sorted(), forKey: "sharedPorts")
        if isOn { return keep(port) }
        for task in tasks.removeValue(forKey: port) ?? [] { task.cancel() }
        (onSpare[port], onThis[port]) = (nil, nil)
    }

    /// Short, for the end of a row.
    func words(for port: Int) -> String {
        if spare.hasRig { return onSpare[port] == .open ? "open to \(spare.title)" : "waiting for \(spare.title)" }
        return onThis[port] == .open ? "open to this Mac’s devices" : "waiting for a device"
    }

    /// What the person has to know or do about it.
    func problem(with port: Int) -> String? {
        for state in [onSpare[port], onThis[port]] { if case .problem(let words)? = state { return words } }
        return nil
    }

    private func keep(_ port: Int) {
        tasks[port] = [true, false].map { isSpare in Task { [weak self] in await self?.keep(port, isSpare: isSpare) } }
    }

    private func note(_ state: State, _ port: Int, isSpare: Bool) {
        // Switched off, or off and on again: this is no longer the one to say.
        guard !Task.isCancelled else { return }
        if isSpare { onSpare[port] = state } else { onThis[port] = state }
    }

    /// Opened again whenever it ends: after the cable, a restart of the rig's server, or a pause.
    private func keep(_ port: Int, isSpare: Bool) async {
        let rig = isSpare ? spare : here
        while !Task.isCancelled {
            var pause = Duration.seconds(2)
            // Only one that answers already: this starts no server and wakes no rig.
            if rig.hasRig, rig.isAnswering == true, !rig.isPaused, let link = rig.linkNow {
                switch await run(port, over: link, of: rig, isSpare: isSpare) {
                case .refused(let words):
                    note(.problem(words), port, isSpare: isSpare)
                    pause = .seconds(30)
                case .tooOld:
                    note(.problem("Update the app on both Macs to share a port."), port, isSpare: isSpare)
                    pause = .seconds(30)
                case .lost:
                    note(.waiting, port, isSpare: isSpare)
                    pause = .seconds(5)
                }
            } else {
                note(.waiting, port, isSpare: isSpare)
            }
            try? await Task.sleep(for: pause)
        }
    }

    private func run(_ port: Int, over link: RigLink, of rig: RigModel, isSpare: Bool) async -> RigTunnel.Ending {
        let tunnel = Task {
            await RigTunnel(over: link, port: port).run { [weak self] in await self?.note(.open, port, isSpare: isSpare) }
        }
        // A pulled cable is not heard on the socket itself for a long time.
        let watch = Task {
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(2))
                if rig.isAnswering != true || rig.linkNow?.isSame(as: link) != true { return tunnel.cancel() }
            }
        }
        defer { watch.cancel() }
        return await withTaskCancellationHandler { await tunnel.value } onCancel: { tunnel.cancel() }
    }
}
