import Foundation
import LabStream
import Observation

/// The rig and its devices, as the menu bar panel and the windows show them.
@Observable
final class RigModel {
    /// Something the rig said about one device: a refusal, or a question before starting it.
    struct Message: Equatable {
        let avd: String
        let text: String
        let asks: Bool
    }

    /// `open mac-mobile-lab.app --args -rig rig-bravo` picks another rig.
    let name = UserDefaults.standard.string(forKey: "rig") ?? "rig-alpha"

    /// Why this Mac can't even try the rig (not paired, for one), or nil.
    private(set) var problem: String?
    /// Nil until the first answer.
    private(set) var isAnswering: Bool?
    private(set) var devices: [RigDevice] = []
    private(set) var activity: RigActivity?
    private(set) var message: Message?
    /// Which link this Mac is on, and how quick it is.
    private(set) var reach: RigReach?
    private(set) var status: RigStatus?
    private(set) var builds: [RigBuilds.Build] = []
    /// The last lines of the build that is going.
    private(set) var log: [String] = []
    /// This Mac's name on the rig.
    private(set) var callsign: String?
    /// Devices with a start or stop on its way to the rig.
    private(set) var busy: Set<String> = []
    /// When this Mac first saw each device starting.
    private(set) var startingSince: [String: Date] = [:]
    /// The last posture set here on each foldable. One that boots starts open.
    var postures: [String: Posture] = [:]
    /// Devices with a window open.
    private(set) var shown: Set<String> = []
    /// Started or shown from this Mac, newest first.
    private(set) var recent = UserDefaults.standard.stringArray(forKey: "recentDevices") ?? []

    @ObservationIgnored private var link: RigLink?
    @ObservationIgnored private var logOf = (build: 0, next: 0)
    @ObservationIgnored private var watchers = 0
    /// How to close each open device window.
    @ObservationIgnored private var close: [String: () -> Void] = [:]
    @ObservationIgnored private var polling: Task<Void, Never>?
    @ObservationIgnored private var logs: [String: DeviceLog] = [:]
    @ObservationIgnored private var logsShown: Set<String> = []

    init() { poll() }

    // MARK: What to show

    var running: [RigDevice] { devices.filter { $0.state != .off } }

    /// Off devices, the ones used lately first.
    var off: [RigDevice] {
        let rank = Dictionary(uniqueKeysWithValues: recent.enumerated().map { ($1, $0) })
        return devices.filter { $0.state == .off }.enumerated()
            .sorted { (rank[$0.element.avd] ?? .max, $0.offset) < (rank[$1.element.avd] ?? .max, $1.offset) }
            .map(\.element)
    }

    func device(_ avd: String) -> RigDevice? { devices.first { $0.avd == avd } }

    /// What the device's memory use is now, when the rig can tell.
    func memory(of avd: String) -> Int? { activity?.workloads.first { $0.id == avd }?.memBytes }

    // MARK: Asking the rig

    func paired() async throws -> RigLink {
        if let link { return link }
        let link = try await RigLink.paired(with: name)
        self.link = link
        callsign = link.callsign
        return link
    }

    /// Often while someone is looking, seldom otherwise: listing devices is real work for the rig.
    private func poll() {
        polling?.cancel()
        polling = Task { [weak self] in
            while !Task.isCancelled {
                await self?.refresh()
                guard let self else { return }
                try? await Task.sleep(for: watchers > 0 || !startingSince.isEmpty ? .seconds(2) : .seconds(15))
            }
        }
    }

    /// For as long as a view that shows the devices is on screen.
    func watch() async {
        watchers += 1
        poll()
        defer { watchers -= 1 }
        while !Task.isCancelled { try? await Task.sleep(for: .seconds(3600)) }
    }

    private func refresh() async {
        do {
            let link = try await paired()
            problem = nil
            async let activity = try? link.activity()
            let devices = try await link.devices()
            let now = await activity
            let reach = watchers > 0 ? try? await link.reach() : reach
            guard !Task.isCancelled else { return }
            self.devices = devices
            self.activity = now
            self.reach = reach
            isAnswering = true
            // Stopped from another Mac or the browser.
            for device in devices where device.state == .stopping { close[device.avd]?() }
            postures = postures.filter { device($0.key)?.state == .running }
            let starting = Set(devices.filter { $0.state == .booting }.map(\.avd))
            startingSince = startingSince.filter { starting.contains($0.key) }
            for avd in starting where startingSince[avd] == nil { startingSince[avd] = .now }
        } catch let error as RigLink.Problem {
            problem = error.localizedDescription
        } catch {
            guard !Task.isCancelled else { return }
            isAnswering = false
            activity = nil
        }
    }

    func start(_ avd: String, confirmed: Bool = false) async {
        remember(avd)
        await act(on: avd) { try await $0.start(avd, confirmed: confirmed) }
    }

    /// Its window goes as soon as the rig agrees; the rig shuts the device down on its own.
    func stop(_ avd: String) async {
        await act(on: avd) {
            let reply = try await $0.stop(avd)
            if reply.ok { close[avd]?() }
            return reply
        }
    }

    private func act(on avd: String, _ action: (RigLink) async throws -> ActionReply) async {
        guard busy.insert(avd).inserted else { return }
        defer { busy.remove(avd) }
        message = nil
        do {
            let reply = try await action(try await paired())
            if !reply.ok { message = Message(avd: avd, text: reply.text, asks: reply.confirm ?? false) }
        } catch let error as RigLink.Problem {
            message = Message(avd: avd, text: error.localizedDescription, asks: false)
        } catch {
            message = Message(avd: avd, text: "\(name) is not answering.", asks: false)
        }
        await refresh()
        poll()
    }

    /// Asks again every second or so while the view that shows it is up.
    func watchStatus() async {
        await repeating { self.status = try await $0.status() }
    }

    func watchBuilds() async {
        await repeating { link in
            self.builds = try await link.builds().builds
            guard let going = self.builds.first(where: { $0.status == .running }) else { return self.log = [] }
            if self.logOf.build != going.id { (self.logOf, self.log) = ((going.id, 0), []) }
            let new = try await link.log(ofBuild: going.id, from: self.logOf.next)
            self.logOf.next = new.next
            self.log = (self.log + new.lines).suffix(4)
        }
    }

    private func repeating(_ ask: (RigLink) async throws -> Void) async {
        while !Task.isCancelled {
            // The devices' own polling says when the rig is gone.
            if let link = try? await paired() { try? await ask(link) }
            try? await Task.sleep(for: .seconds(1.5))
        }
    }

    func cancel(_ build: RigBuilds.Build) async { _ = try? await paired().cancel(build: build.id) }

    /// "Thunderbolt · 2 ms", once the rig has answered.
    var linkText: String? {
        reach.map { "\($0.isThunderbolt ? "Thunderbolt" : "Network") · \(max(1, Int($0.ms.rounded()))) ms" }
    }

    func dismissMessage() { message = nil }

    // MARK: Windows

    func windowOpened(_ avd: String, close: @escaping () -> Void) {
        shown.insert(avd)
        self.close[avd] = close
        remember(avd)
    }

    func windowClosed(_ avd: String) {
        shown.remove(avd)
        close[avd] = nil
        dropLog(of: avd)
    }

    // MARK: Logs

    /// Kept while the device's window or its log window is open, so one can close and the other go on.
    func log(of avd: String) -> DeviceLog {
        if let log = logs[avd] { return log }
        let log = DeviceLog()
        logs[avd] = log
        return log
    }

    func logOpened(_ avd: String) { logsShown.insert(avd) }

    func logClosed(_ avd: String) {
        logsShown.remove(avd)
        dropLog(of: avd)
    }

    private func dropLog(of avd: String) {
        if !shown.contains(avd), !logsShown.contains(avd) { logs[avd] = nil }
    }

    private func remember(_ avd: String) {
        recent = Array(([avd] + recent.filter { $0 != avd }).prefix(8))
        UserDefaults.standard.set(recent, forKey: "recentDevices")
    }
}
