import AppKit
import CoreGraphics
import Foundation
import MobileRigSetup
import MobileRigShell
import MobileRigStream
import Network
import Observation

/// The rig and its devices, as the panel and the windows show them.
@Observable
final class RigModel {
    /// Something the rig said about one device: a refusal, or a question before starting it.
    struct Message: Equatable {
        let avd: String
        let text: String
        let asks: Bool
        var isGood = false
        /// What it asks about is a simulator with all of iOS.
        var isWhole = false
    }

    /// The spare Mac, or the Mac this runs on as a rig for itself.
    enum Place { case spare, here }
    let place: Place
    var isHere: Bool { place == .here }
    /// Which Mac a device's window is of, in the panel's words. Nil while there is only this one.
    var placeName: String? { isHere ? spare?.hasRig == true ? "This Mac" : nil : "Spare Mac" }
    /// Set for this Mac's own devices only.
    @ObservationIgnored private weak var spare: RigModel?

    /// Both Macs can have a device of one name, so windows and agents know this Mac's by another.
    func windowID(_ avd: String) -> String { isHere ? Self.hereMark + avd : avd }
    static let hereMark = "here."

    /// `open MobileRig.app --args -rig rig-bravo` picks another rig.
    private(set) var name = savedName
    /// What System Settings calls the rig. The callsign stays its identity, in keys and logs.
    private(set) var computer = UserDefaults.standard.string(forKey: "computer.\(savedName)")
    var title: String { isHere ? "This Mac" : computer ?? name }
    var canMakeDevices: Bool { hasRig && isAnswering == true && problem == nil && !isPaused }
    /// How installing a build went, by project.
    var buildNotes: [String: String] = [:]
    /// Why a project was not added, built or cleared.
    var buildProblem: String?
    @ObservationIgnored private var hasAskedName = false

    /// For words shown where no model is at hand, such as a dialog's.
    static func shownName(of rig: String) -> String {
        UserDefaults.standard.string(forKey: "computer.\(rig)") ?? rig
    }
    /// A Mac as the screen names it.
    func title(of peer: RigStatus.Peer) -> String {
        peer.name == callsign ? myTitle : peer.computer ?? peer.name
    }
    var myTitle: String { Host.current().localizedName ?? "This Mac" }
    static var savedName: String {
        // One named at launch is meant, pinned or not.
        if let named = UserDefaults.standard.volatileDomain(forName: UserDefaults.argumentDomain)["rig"] as? String { return named }
        let saved = UserDefaults.standard.string(forKey: "rig") ?? UserDefaults.standard.string(forKey: MacSetup.unfinished)
        return RigTrust().rig(preferred: saved) ?? saved ?? "rig-alpha"
    }

    /// False on a Mac used on its own: nothing is asked of a rig it never had.
    private(set) var hasRig = RigModel.isPaired
    private static var isPaired: Bool {
        if UserDefaults.standard.volatileDomain(forName: UserDefaults.argumentDomain)["rig"] != nil { return true }
        let saved = UserDefaults.standard.string(forKey: "rig"), unfinished = UserDefaults.standard.string(forKey: MacSetup.unfinished)
        // Its certificate comes before the rig is ready, and until then there is nothing to ask it.
        guard let found = RigTrust().rig(preferred: saved ?? unfinished) else { return false }
        return saved != nil || found != unfinished
    }

    /// Why this Mac can't even try the rig (not paired, for one), or nil.
    private(set) var problem: String?
    /// Nil until the first answer.
    private(set) var isAnswering: Bool?
    /// No Mac is at the other end of the Thunderbolt cable, so the rig itself may be fine.
    private(set) var isUnplugged = false
    /// Why something asked of the rig came to nothing.
    var noAnswer: String {
        if isHere { return "This Mac’s devices are not answering. Quit MobileRig and open it again." }
        guard isUnplugged else { return "\(title) is not answering." }
        return wireless == nil ? "The Thunderbolt cable is unplugged." : "The cable is unplugged, and \(title) does not answer over Wi-Fi."
    }
    /// The rig's name on Wi-Fi. It says so over the cable, once wireless is on there.
    private(set) var wireless = UserDefaults.standard.string(forKey: "wireless.\(savedName)").flatMap { RigLink.isWirelessName($0) ? $0 : nil }
    /// The rig is reached over Wi-Fi now.
    var isOnWiFi: Bool { isAnswering == true && reach?.isThunderbolt == false }
    /// A build that went on when the rig was last heard. It needs no Mac connected.
    var buildLeftRunning: RigBuilds.Build? { isAnswering == false ? builds.first(where: \.isGoing) : nil }
    /// The problem is the rig's version, which setting up again would not mend.
    private(set) var needsUpdate = false
    /// Someone at the rig paused it: it takes no boot, build or install.
    var isPaused: Bool { isAnswering == true && saysPaused }
    private var saysPaused = false
    /// Nothing on the rig was booted or opened from this Mac yet.
    var isFirstRun: Bool { !devices.isEmpty && running.allSatisfy(\.isPhone) && !devices.contains { recent.contains($0.avd) } }
    private(set) var devices: [RigDevice] = []
    /// The apps in droidsim, which have windows like devices. Only for this Mac.
    @ObservationIgnored weak var droidsim: QuickRunModel?
    /// Devices being made on the rig, whichever Mac asked.
    private(set) var additions: [RigAddition] = []
    /// The names of those this Mac asked for, to say how each ended.
    @ObservationIgnored private var asked: Set<String> = []
    /// The device a delete was asked for, and what would go with it.
    var deleting: (device: RigDevice, takes: RigBelongings)?
    private(set) var activity: RigActivity?
    private(set) var load = MacLoad()
    var message: Message?
    /// Which link this Mac is on, and how quick it is.
    private(set) var reach: RigReach?
    private(set) var status: RigStatus?
    private(set) var builds: [RigBuilds.Build] = []
    @ObservationIgnored private var newestBuild = 0
    private var platforms: [String: [RigDevice.Platform]] = [:]
    /// What the rig has the source of.
    private(set) var projects: [String] = []
    private(set) var hasProjectList = false
    /// Where each project is on this Mac, for those added here.
    private(set) var folders = UserDefaults.standard.dictionary(forKey: "projectFolders") as? [String: String] ?? [:]
    /// The project whose source is on its way to the rig.
    private(set) var sending: String?
    private(set) var removing: String?
    /// The last copy to the rig was started and did not end well.
    @ObservationIgnored private var sendFailed = false
    /// What the last send of a project left behind.
    private(set) var leftOut: [String: String] = [:]
    /// Settings files git ignores, by project, and whether the person lets each go along with a build.
    private var config = UserDefaults.standard.dictionary(forKey: "projectConfig") as? [String: [String: Bool]] ?? [:]
    /// Why this Mac's GitHub access is not lent to a project's builds, when they may need it.
    private var gitHubNotes: [String: String] = [:]
    @ObservationIgnored private var gitReads: [String: Task<Void, Never>] = [:]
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
    private(set) var recent: [String]
    /// Made while the app was open and not booted yet, newest first. Not in `recent`, which says what was used.
    private var made: [String] = []
    private var recentKey: String { isHere ? "recentDevicesHere" : "recentDevices" }

    /// This Mac's own Wi-Fi phones, which no rig is needed for.
    let phones: PhonesModel
    let agent: AgentAccess
    /// The device windows that are streaming, for the agent to use the one a person sees.
    @ObservationIgnored var screens: [String: DeviceModel] = [:]

    @ObservationIgnored private var link: RigLink?
    @ObservationIgnored private var usesWiFi = false
    /// Says when the cable comes or goes, sooner than the next look.
    @ObservationIgnored private let network = NWPathMonitor()
    @ObservationIgnored private var watchers = 0
    @ObservationIgnored private var loadWatchers = 0
    /// How to close each open device window.
    @ObservationIgnored private var close: [String: () -> Void] = [:]
    @ObservationIgnored private var polling: Task<Void, Never>?
    @ObservationIgnored private var logs: [String: DeviceLog] = [:]
    @ObservationIgnored private var logsShown: Set<String> = []
    /// Logs an agent asked for, kept coming until the device's window closes: it asks again and again.
    @ObservationIgnored private var logsForAgent: Set<String> = []

    /// The spare Mac's devices, and this Mac's phones. The rig itself has no rig to ask.
    init() {
        (place, phones, agent) = (.spare, PhonesModel(), AgentAccess())
        recent = UserDefaults.standard.stringArray(forKey: "recentDevices") ?? []
        guard Role.saved != .rig else { return }
        poll()
        network.pathUpdateHandler = { [weak self] _ in Task { @MainActor in self?.poll() } }
        network.start(queue: .global(qos: .utility))
    }

    /// This Mac's own simulators and emulators. Nothing is started or asked until something shows them.
    init(besides spare: RigModel) {
        (place, phones, agent, self.spare) = (.here, spare.phones, spare.agent, spare)
        recent = UserDefaults.standard.stringArray(forKey: "recentDevicesHere") ?? []
        (name, computer, hasRig, wireless) = ("this-mac", nil, true, nil)
    }

    /// After pairing: the rig this Mac now belongs to.
    func use(_ rig: String) {
        UserDefaults.standard.set(rig, forKey: "rig")
        (name, link, problem, isAnswering, hasRig) = (rig, nil, nil, nil, true)
        needsUpdate = false
        remember(wireless: nil)
        (usesWiFi, isUnplugged) = (false, false)
        // Another rig counts its builds from 1.
        (builds, hasProjectList, newestBuild) = ([], false, 0)
        Shell.reachRig(at: nil)
        (computer, hasAskedName) = (UserDefaults.standard.string(forKey: "computer.\(rig)"), false)
        poll()
    }

    // MARK: What to show

    var running: [RigDevice] { devices.filter { $0.state != .off } }

    /// Off devices: those just made, then the ones used lately.
    var off: [RigDevice] {
        let rank = Dictionary((made + recent).enumerated().map { ($1, $0) }, uniquingKeysWith: min)
        return devices.filter { $0.state == .off }.enumerated()
            .sorted { (rank[$0.element.avd] ?? .max, $0.offset) < (rank[$1.element.avd] ?? .max, $1.offset) }
            .map(\.element)
    }

    func device(_ avd: String) -> RigDevice? { devices.first { $0.avd == avd } ?? phones.device(avd) ?? droidsim?.device(avd) }

    /// What the device's memory use is now, when the rig can tell.
    func memory(of avd: String) -> Int? { activity?.workloads.first { $0.id == avd }?.memBytes }

    // MARK: Asking the rig

    func paired() async throws -> RigLink {
        if isHere {
            // Asked each time: a server that ended is started again, on another port.
            let link = try await LocalServer.shared.reach()
            (self.link, callsign) = (link, link.callsign)
            return link
        }
        if let link { return link }
        let link = try await RigLink.paired(with: name, wireless: usesWiFi ? wireless : nil)
        self.link = link
        callsign = link.callsign
        return link
    }

    /// For a stream, which moves over when the link does.
    var linkNow: RigLink? { link }

    private func remember(wireless host: String?) {
        guard wireless != host else { return }
        wireless = host
        UserDefaults.standard.set(host, forKey: "wireless.\(name)")
    }

    /// The rig by the cable, or by Wi-Fi while the cable is out. The cable always comes first.
    private func reachRig() async throws -> (RigLink, RigReach) {
        if wireless != nil {
            let wantsWiFi = await !Bridge.state().isConnected
            try Task.checkCancellation()
            if wantsWiFi != usesWiFi { switchLink(toWiFi: wantsWiFi) }
        }
        let link = try await paired()
        return (link, try await link.reach())
    }

    private func switchLink(toWiFi: Bool) {
        (usesWiFi, link) = (toWiFi, nil)
        Shell.reachRig(at: toWiFi ? wireless : nil)
    }

    /// Often while someone is looking, seldom otherwise: listing devices is real work for the rig.
    private func poll() {
        guard hasRig else { return }
        polling?.cancel()
        polling = Task { [weak self] in
            while !Task.isCancelled {
                await self?.refresh()
                guard let self else { return }
                if isHere, watchers == 0, shown.isEmpty, startingSince.isEmpty, additions.allSatisfy({ $0.phase == .failed }) { return }
                try? await Task.sleep(for: watchers > 0 || !startingSince.isEmpty || additions.contains { $0.phase != .failed } ? .seconds(2) : .seconds(15))
            }
        }
    }

    /// For as long as a view that shows the devices is on screen.
    func watch() async {
        watchers += 1
        poll()
        defer { watchers -= 1 }
        await untilCanceled()
    }

    /// For a view that says how busy and warm that Mac is: a tool runs there for it, only while asked.
    func watchLoad() async {
        loadWatchers += 1
        defer { loadWatchers -= 1 }
        await untilCanceled()
    }

    func refresh() async {
        do {
            // First, so another version is said as such and not as a reply that can't be read.
            let (link, reach) = try await reachRig()
            (problem, needsUpdate) = (nil, false)
            // Macmon takes a second to begin, so the first look goes without it and the memory is there at once.
            // What the rig takes is work to find out: only for a view that shows it.
            let isWatched = watchers > 0, wantsLoad = loadWatchers > 0 && self.activity != nil
            async let activity = isWatched ? try? link.activity(withHardware: wantsLoad) : nil
            let list = try await link.devices(), devices = list.devices
            guard !Task.isCancelled else { return }
            // An addition that has gone and left a device of its name was made.
            let done = additions.filter { one in one.phase != .failed && !list.additions.contains { $0.id == one.id } }.map(\.name)
            if !done.isEmpty { made = devices.filter { done.contains($0.name) }.map(\.avd) + made }
            self.devices = devices
            tellAdditions(list.additions, made: done.filter { name in devices.contains { $0.name == name } })
            additions = list.additions
            (isAnswering, isUnplugged) = (true, false)
            // With the list, or a paused rig's devices look ready to boot for a moment.
            if let paused = list.paused { saysPaused = paused }
            // After the list, which must not wait for macmon to begin.
            let now = await activity
            guard !Task.isCancelled else { return }
            saysPaused = list.paused ?? now?.paused ?? false
            // The last one stays for a panel that opens: it is put right within a moment.
            if isWatched {
                self.activity = now
                load.add(now?.memory, now?.hardware, asked: wantsLoad)
            }
            self.reach = reach
            if !isHere { remember(wireless: reach.wireless) }
            // Also how one ended that ran on while the rig was away.
            // And once at the start: a build may be going that an earlier run of the app started.
            if builds.contains(where: \.isGoing) || (!isHere && !hasProjectList) { await loadProjects() }
            if !isHere, !hasAskedName, let status = try? await link.status() {
                hasAskedName = true
                computer = status.computer
                UserDefaults.standard.set(computer, forKey: "computer.\(name)")
            }
            // Stopped from another Mac, or by a pause at the rig.
            for device in devices where device.state == .stopping || isPaused { close[device.avd]?() }
            postures = postures.filter { device($0.key)?.state == .running }
            let starting = Set(devices.filter { $0.state == .booting }.map(\.avd))
            startingSince = startingSince.filter { starting.contains($0.key) }
            for avd in starting where startingSince[avd] == nil { startingSince[avd] = .now }
        } catch let error as RigLink.Problem {
            problem = error.localizedDescription
            if case .otherVersion = error { needsUpdate = true }
        } catch {
            guard !Task.isCancelled else { return }
            if isHere {
                (isAnswering, activity, load) = (false, nil, MacLoad())
                problem = (error as? Shell.Failure)?.localizedDescription
                return
            }
            let cable = await Bridge.state()
            guard !Task.isCancelled else { return }
            (isAnswering, isUnplugged) = (false, !cable.isConnected)
            (activity, load) = (nil, MacLoad())
        }
    }

    /// `whole`: a simulator with all of iOS, not the light one.
    func start(_ avd: String, whole: Bool = false, confirmed: Bool = false) async {
        remember(avd)
        await act(on: avd, whole: whole) { try await $0.start(avd, whole: whole, confirmed: confirmed) }
    }

    /// Its window goes as soon as the rig agrees; the rig shuts the device down on its own.
    func stop(_ avd: String) async {
        await act(on: avd) {
            let reply = try await $0.stop(avd)
            if reply.ok { close[avd]?() }
            return reply
        }
    }

    // MARK: Adding and deleting

    private var oldServer: String { isHere ? noAnswer : "The rig server on \(title) is too old for this. Update the app on both Macs." }

    /// Nil with the reason why there is none.
    func catalog() async -> (catalog: RigCatalog?, problem: String?) {
        do { return (try await paired().catalog(), nil) } catch let error as URLError where error.code == .badServerResponse {
            return (nil, oldServer)
        } catch { return (nil, noAnswer) }
    }

    /// Nil when it is on its way, else why not.
    func add(_ new: RigNewDevice) async -> String? {
        guard let reply = try? await paired().add(new) else { return "\(title) did not take it. Check that it answers and that its app is up to date." }
        if reply.ok {
            asked.insert(new.name)
            Notices.askLeave()
        }
        await refresh()
        poll()
        return reply.ok ? nil : reply.text
    }

    func cancel(_ addition: RigAddition) async {
        if addition.phase != .failed { asked.remove(addition.name) }
        _ = try? await paired().cancel(adding: addition.id)
        await refresh()
    }

    func retry(_ addition: RigAddition) async {
        // The failed one goes only once the new one is taken.
        if let why = await add(.init(model: addition.model, system: addition.system, name: addition.name)) {
            message = Message(avd: "", text: why, asks: false)
        } else {
            await cancel(addition)
        }
    }

    /// Finds out what a delete would take, then `deleting` asks the person.
    func askToDelete(_ device: RigDevice) async {
        guard busy.insert(device.avd).inserted else { return }
        defer { busy.remove(device.avd) }
        message = nil
        do { deleting = (device, try await paired().belongings(of: device.avd)) } catch let error as URLError where error.code == .badServerResponse {
            message = Message(avd: device.avd, text: "\(device.name) can't be deleted now. Look again in a moment\(isHere ? "." : ", and if it is still there, update the app on both Macs.")", asks: false)
        } catch { message = Message(avd: device.avd, text: noAnswer, asks: false) }
    }

    func delete(_ device: RigDevice, key: String) async {
        close[device.avd]?()
        await act(on: device.avd) { try await $0.delete(device.avd, key: key) }
    }

    private func act(on avd: String, whole: Bool = false, _ action: (RigLink) async throws -> ActionReply) async {
        guard busy.insert(avd).inserted else { return }
        defer { busy.remove(avd) }
        message = nil
        do {
            let reply = try await action(try await paired())
            if !reply.ok { message = Message(avd: avd, text: reply.text, asks: reply.confirm ?? false, isWhole: whole) }
        } catch let error as RigLink.Problem {
            message = Message(avd: avd, text: error.localizedDescription, asks: false)
        } catch {
            message = Message(avd: avd, text: noAnswer, asks: false)
        }
        await refresh()
        poll()
    }

    /// Asks again while the view that shows it is up.
    func watchStatus(every pause: Duration) async {
        await repeating(every: pause) { self.status = try await $0.status() }
    }

    /// Once: for a view that only needs to know whether there are any, and after a change to them.
    func loadProjects() async {
        if let now = try? await paired().builds() { take(now) }
    }

    /// A device may first download gigabytes.
    private func tellAdditions(_ now: [RigAddition], made: [String]) {
        for name in made where asked.remove(name) != nil {
            Notices.say(
                "\(name) is ready", "It’s on \(title).", id: "device-\(name)",
                about: .init(isHere: isHere, device: devices.first { $0.name == name }?.avd), buttons: [(.boot, "Boot")])
        }
        for one in now where one.phase == .failed && asked.remove(one.name) != nil {
            Notices.say(
                "\(one.name) wasn’t made", one.error ?? "\(title) didn’t say why.", id: "device-\(one.name)", about: .init(isHere: isHere), buttons: [(.open, "Open")])
        }
    }

    /// Only of builds this Mac started, and not of old ones. One that was stopped was stopped by a person.
    private func tellBuilds(_ now: [RigBuilds.Build]) {
        defer { newestBuild = max(newestBuild, now.map(\.id).max() ?? 0) }
        guard hasProjectList else { return }
        for one in now where one.by == callsign && (one.id > newestBuild || builds.contains { $0.id == one.id && $0.isGoing }) {
            let system = one.target == .ios ? "iOS" : "Android"
            var about = Notices.Subject(project: one.project, build: one.id)
            switch one.status {
            case .passed:
                let took = one.took.map { ", in " + $0.formatted(.units(allowed: [.hours, .minutes, .seconds], width: .wide, maximumUnitCount: 2)) }
                // The one used last of those that could take it.
                let running = takers(of: one)
                let device = recent.lazy.compactMap { avd in running.first { $0.avd == avd } }.first ?? running.first
                about.device = device?.avd
                Notices.say(
                    "\(one.project) is built", "\(system)\(took ?? "").", id: "build-\(one.id)", about: about,
                    buttons: (device.map { [(.install, "Install on \($0.name)")] } ?? []) + [(.open, "Open")])
            case .failed:
                Notices.say(
                    "\(one.project) didn’t build", "\(system). \(one.error ?? "Its output says why.")", id: "build-\(one.id)", about: about,
                    buttons: [(.output, "Show Output"), (.again, "Build Again")])
            case .queued, .running, .canceled: break
            }
        }
    }

    /// The running devices a build can go on: not a real iPhone, which takes only a signed app.
    func takers(of build: RigBuilds.Build) -> [RigDevice] {
        (devices + phones.devices).filter { $0.platform == build.target && $0.state == .running && $0.kind != .iphone }
    }

    private func take(_ now: RigBuilds) {
        tellBuilds(now.builds)
        (projects, builds, platforms, hasProjectList) = (now.projects, now.builds, now.platforms ?? [:], true)
    }

    func watchBuilds(every pause: Duration = .seconds(1.5)) async {
        await repeating(every: pause) { self.take(try await $0.builds()) }
    }

    private func repeating(every pause: Duration, _ ask: (RigLink) async throws -> Void) async {
        while !Task.isCancelled {
            // The devices' own polling says when the rig is gone.
            if let link = try? await paired() { try? await ask(link) }
            try? await Task.sleep(for: pause)
        }
    }

    func cancel(_ build: RigBuilds.Build) async { _ = try? await paired().cancel(build: build.id) }

    /// What its recipe builds for: the folder's here, since Build sends that one, else the rig's copy.
    func platforms(of project: String) -> [RigDevice.Platform] {
        let here = folders[project].flatMap { try? Project(folder: URL(filePath: $0)).platforms.compactMap(RigDevice.Platform.init) }
        let known = here ?? platforms[project] ?? []
        return known.isEmpty ? [.android] : known
    }

    func hasFolder(_ project: String) -> Bool {
        folders[project].map { FileManager.default.fileExists(atPath: "\($0)/mobilerig.toml") } ?? false
    }

    /// Sends a folder's source to the rig and remembers it. Nil when it is there, else why not.
    /// `expected` is the project whose page asked: another's folder would overwrite that one.
    func add(_ folder: URL, as expected: String? = nil) async -> String? {
        do {
            let project = try Project(folder: folder)
            guard expected == nil || project.name == expected else {
                return "That folder is \(project.name), not \(expected!). Nothing was sent."
            }
            try await send(project)
            folders[project.name] = folder.path
            UserDefaults.standard.set(folders, forKey: "projectFolders")
            return nil
        } catch {
            return await why(error)
        }
    }

    /// A pulled cable shows as many different errors.
    private func why(_ error: Error) async -> String {
        guard !(error is URLError) else {
            await refresh()
            return noAnswer
        }
        guard sendFailed, await !Bridge.state().isConnected else { return error.localizedDescription }
        return "The Thunderbolt cable was unplugged before everything was sent. Connect it and try again."
    }

    private func send(_ project: Project) async throws {
        guard sending == nil else { throw Shell.Failure("\(sending!) is still being sent.") }
        guard !isPaused else { throw Shell.Failure("\(title) is paused. Resume it there.") }
        guard removing != project.name else { throw Shell.Failure("\(project.name) is being removed.") }
        (sending, sendFailed) = (project.name, false)
        defer { sending = nil }
        // A copy under a running build would change the files it is reading.
        let now = try await paired().builds()
        guard !now.builds.contains(where: { $0.project == project.name && $0.isGoing }) else {
            throw Shell.Failure("\(project.name) is being built. Wait for it, or stop it.")
        }
        let found = try await project.config()
        let chosen = found.asked.filter { config[project.name]?[$0] == true }
        guard chosen.isEmpty || now.clearsConfig == true else {
            throw Shell.Failure("\(title) runs an older MobileRig, which would keep \(chosen[0]). Update the app there first.")
        }
        sendFailed = true
        let submodules = try await project.send(to: name, config: chosen)
        sendFailed = false
        let stayed = found.kept + found.asked.filter { !chosen.contains($0) }
        let notes = [
            submodules.isEmpty ? nil : "Submodules are not sent: \(submodules.joined(separator: ", ")).",
            stayed.isEmpty ? nil : "Kept on this Mac: \(stayed.joined(separator: ", ")).",
        ].compactMap(\.self)
        leftOut[project.name] = notes.isEmpty ? nil : notes.joined(separator: " ")
        await loadProjects()
    }

    /// The project's settings files, and whether each goes along. New ones are ticked, for the person to see first.
    func configChoices(for project: String) async -> [String: Bool] {
        guard let folder = folders[project], let found = try? await Project(folder: URL(filePath: folder)).config().asked else { return [:] }
        return Dictionary(uniqueKeysWithValues: found.map { ($0, config[project]?[$0] ?? true) })
    }

    func isDecided(_ choices: [String: Bool], for project: String) -> Bool { choices.keys.allSatisfy { config[project]?[$0] != nil } }

    func decide(_ choices: [String: Bool], for project: String) {
        config[project, default: [:]].merge(choices) { $1 }
        UserDefaults.standard.set(config, forKey: "projectConfig")
    }

    /// What the person has to know about a project's last send.
    func sendNotes(for project: String) -> String? {
        let notes = [leftOut[project], gitHubNotes[project]].compactMap(\.self)
        return notes.isEmpty ? nil : notes.joined(separator: " ")
    }

    /// Lets the project's builds read private GitHub repos through this Mac until they are done. Returns once a build may start.
    private func lendGitHub(to project: Project) async {
        gitReads.removeValue(forKey: project.name)?.cancel()
        gitHubNotes[project.name] = nil
        guard let owners = try? await project.gitHubOwners(), !owners.isEmpty else { return }
        guard await GitHubAccess.works() else {
            gitHubNotes[project.name] = "GitHub does not accept this Mac’s SSH key, so a build can’t read private repos."
            return
        }
        let (ready, isReady) = AsyncStream<Void>.makeStream()
        gitReads[project.name] = Task { [weak self] in
            while !Task.isCancelled, let self {
                var ending = RigTunnel.Ending.lost
                if let link = try? await self.paired() {
                    ending = await self.whileReached(by: link) {
                        await RigGitReads(over: link, project: project.name, owners: owners).run { isReady.yield() }
                    }
                }
                switch ending {
                case .done: return isReady.finish()
                case .refused(let words): self.gitHubNotes[project.name] = words
                case .tooOld: self.gitHubNotes[project.name] = "Update the app on \(self.title) so that a build can read private repos."
                case .lost: break
                }
                // Only a lost link is worth another try, and only while a build may still ask.
                if ending != .lost { return isReady.finish() }
                try? await Task.sleep(for: .seconds(2))
                if let now = try? await self.paired().builds(), !now.builds.contains(where: { $0.project == project.name && $0.isGoing }) { return isReady.finish() }
            }
        }
        let patience = Task {
            try? await Task.sleep(for: .seconds(10))
            isReady.finish()
        }
        for await _ in ready { break }
        patience.cancel()
    }

    /// Works over a link for as long as the rig is reached by it: a pulled cable is not heard on a socket itself for a long time.
    func whileReached(by link: RigLink, _ work: @escaping @Sendable () async -> RigTunnel.Ending) async -> RigTunnel.Ending {
        let task = Task { await work() }
        let watch = Task {
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(2))
                if isAnswering != true || linkNow?.isSame(as: link) != true { return task.cancel() }
            }
        }
        defer { watch.cancel() }
        return await withTaskCancellationHandler { await task.value } onCancel: { task.cancel() }
    }

    /// Nil when they are gone, else why not.
    func clearBuilds(of project: String) async -> String? {
        guard let reply = try? await paired().clearBuilds(of: project) else { return noAnswer }
        await loadProjects()
        return reply.ok ? nil : reply.text
    }

    /// Nil when it is gone from the rig, else why not. The folder on this Mac is not touched.
    func removeProject(_ project: String) async -> String? {
        guard sending != project else { return "\(project) is still being sent." }
        if let removing { return "\(removing) is still being removed." }
        removing = project
        defer { removing = nil }
        guard let reply = try? await paired().removeProject(project) else { return noAnswer }
        guard reply.ok else { return reply.text }
        (folders[project], leftOut[project], buildNotes[project], config[project], gitHubNotes[project]) = (nil, nil, nil, nil, nil)
        UserDefaults.standard.set(folders, forKey: "projectFolders")
        UserDefaults.standard.set(config, forKey: "projectConfig")
        await loadProjects()
        return nil
    }

    /// Nil when it is queued, else why not. A project added here sends its latest changes first.
    func build(_ project: String, for platform: RigDevice.Platform) async -> String? {
        if let folder = folders[project] {
            do {
                let found = try Project(folder: URL(filePath: folder))
                guard found.name == project else { throw Shell.Failure("That folder now holds \(found.name). Add \(project)'s folder again.") }
                try await send(found)
                await lendGitHub(to: found)
            } catch {
                return await why(error)
            }
        }
        let reply = try? await paired().build(project, for: platform)
        if reply?.ok != true { gitReads.removeValue(forKey: project)?.cancel() } else { Notices.askLeave() }
        guard let reply else { return noAnswer }
        await loadProjects()
        return reply.ok ? nil : reply.text
    }

    /// One build at a time goes onto a device, whichever page asked.
    private(set) var installingBuild: Int?

    func install(_ build: RigBuilds.Build, on avd: String) async -> String {
        guard installingBuild == nil else { return "One app at a time" }
        installingBuild = build.id
        defer { installingBuild = nil }
        if device(avd)?.kind == .wifi { return await installOnPhone(build, on: avd) }
        return (try? await paired().install(build: build.id, on: avd))?.text ?? noAnswer
    }

    private(set) var savingBuild: Int?

    /// Brings a passed build's app to Downloads and shows it in Finder. Nothing there is written over.
    func saveToDownloads(_ build: RigBuilds.Build) async -> String {
        guard savingBuild == nil else { return "One download at a time" }
        savingBuild = build.id
        defer { savingBuild = nil }
        let (base, type) = ("\(build.project.replacing("/", with: "-")) build \(build.id)", build.target == .ios ? "zip" : "apk")
        var (file, copy) = (URL.downloadsDirectory.appending(path: "\(base).\(type)"), 1)
        while FileManager.default.fileExists(atPath: file.path) {
            copy += 1
            file = URL.downloadsDirectory.appending(path: "\(base) \(copy).\(type)")
        }
        do { try await paired().download(build: build.id, to: file) } catch {
            return "The build did not get here from \(title)."
        }
        NSWorkspace.shared.activateFileViewerSelecting([file])
        return "Saved to Downloads as \(file.lastPathComponent)"
    }

    /// The rig can't reach a phone on this Mac's Wi-Fi: its build is brought here first.
    private func installOnPhone(_ build: RigBuilds.Build, on avd: String) async -> String {
        guard installs[avd] == nil, let phone = device(avd) else { return "One app at a time" }
        installs[avd] = Install(app: build.project, words: "Copying")
        let apk = URL.temporaryDirectory.appending(path: "mobilerig-build-\(UUID().uuidString).apk")
        defer {
            installs[avd] = nil
            try? FileManager.default.removeItem(at: apk)
        }
        do { try await paired().download(build: build.id, to: apk) } catch {
            return "The build did not get here from \(title)."
        }
        installs[avd]?.words = "Installing"
        let outcome = await phones.install(apk, on: avd)
        guard outcome.ok else { return outcome.text }
        let appId = build.artifact?.appId
        let isOpen = if let appId { await phones.open(appId, on: avd) } else { false }
        return isOpen ? "Installed and opened on \(phone.name)." : "Installed on \(phone.name). Open the app on the phone."
    }

    /// A build's lines from one on. A long log takes a few of these.
    func log(of build: Int, from line: Int) async -> RigBuildLog? { try? await paired().log(ofBuild: build, from: line) }

    /// All of a build's output so far, then the new lines while it goes on.
    func followLog(of id: Int, show: ([String]) -> Void) async {
        var lines: [String] = [], next = 0
        while !Task.isCancelled {
            guard let more = await log(of: id, from: next) else {
                try? await Task.sleep(for: .seconds(2))
                continue
            }
            guard !Task.isCancelled else { return }
            if !more.lines.isEmpty {
                lines = (lines + more.lines).suffix(4000)
                show(lines)
            }
            let isAtEnd = more.next == next || more.lines.isEmpty
            next = more.next
            if isAtEnd {
                guard more.build.isGoing else { return }
                try? await Task.sleep(for: .seconds(1))
            }
        }
    }

    /// The end of a finished build's output, for a build that is not on screen.
    func output(of build: Int) async -> [String] {
        var lines: [String] = [], next = 0
        while let more = await log(of: build, from: next), !more.lines.isEmpty, more.next > next {
            (lines, next) = ((lines + more.lines).suffix(4000), more.next)
        }
        return lines
    }

    // MARK: Installing an app file

    struct Install: Equatable {
        let app: String
        /// How much has left this Mac, 0 to 1; nil while it is packed here or installed there.
        var sent: Double?
        var words = "Preparing"
    }

    /// Apps on their way, by device.
    private(set) var installs: [String: Install] = [:]

    /// Any paired Mac may install, also one that is only watching: that is the rig's rule.
    func install(_ files: [URL], on avd: String) async -> (ok: Bool, text: String) {
        guard installs[avd] == nil, files.count == 1, let file = files.first else { return (false, "One app at a time") }
        guard let device = device(avd), device.state == .running else { return (false, "The device is not running") }
        let app = file.deletingPathExtension().lastPathComponent
        installs[avd] = Install(app: app)
        if device.kind == .iphone {
            defer { installs[avd] = nil }
            installs[avd]?.words = "Installing"
            return await phones.install(iPhoneApp: file, on: avd)
        }
        if device.kind == .wifi {
            defer { installs[avd] = nil }
            do {
                // An .apk is sent as it is, so nothing is made in the folder.
                let apk = try await AppFile.ready(file, for: .android, in: .temporaryDirectory)
                installs[avd]?.words = "Installing"
                return await phones.install(apk, on: avd)
            } catch {
                return (false, error.localizedDescription)
            }
        }
        let folder = URL.temporaryDirectory.appending(path: "mobilerig-install-\(UUID().uuidString)")
        defer {
            installs[avd] = nil
            try? FileManager.default.removeItem(at: folder)
        }
        do {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            let upload = try await AppFile.ready(file, for: device.platform, in: folder)
            let reply = try await paired().install(upload, on: avd) { [weak self] sent in
                Task { @MainActor in self?.progressed(avd, to: sent) }
            }
            return (reply.ok, reply.ok ? "Installed \(app)" : reply.text)
        } catch let problem as AppFile.Problem {
            return (false, problem.localizedDescription)
        } catch let problem as RigLink.Problem {
            return (false, problem.localizedDescription)
        } catch {
            return (false, "\(app) did not get to \(title)")
        }
    }

    private func progressed(_ avd: String, to sent: Double) {
        // Each report hops here on its own, so a late one must not move the bar back.
        guard let now = installs[avd], now.words != "Installing", sent > now.sent ?? 0 else { return }
        installs[avd]?.sent = sent < 1 ? sent : nil
        installs[avd]?.words = sent < 1 ? "Sending" : "Installing"
    }

    /// What it would take, before it runs.
    func expectedMemory(of avd: String) -> Int? { status?.emulators?.first { $0.avd == avd }?.expected }

    /// Says something about a device where the list shows it.
    func say(_ text: String, about avd: String, isGood: Bool) {
        message = Message(avd: avd, text: text, asks: false, isGood: isGood)
    }

    /// "Thunderbolt · 2 ms", once the rig has answered.
    var linkText: String? {
        reach.map { "\($0.isThunderbolt ? "Thunderbolt" : "Wi-Fi") · \(max(1, Int($0.ms.rounded()))) ms" }
    }

    func dismissMessage() { message = nil }

    // MARK: Phones

    /// Its window goes first: nothing should be reading a phone that is being let go.
    func disconnect(_ avd: String) async {
        guard busy.insert(avd).inserted else { return }
        defer { busy.remove(avd) }
        close[avd]?()
        await phones.disconnect(avd)
    }

    func connect(_ avd: String) async {
        guard busy.insert(avd).inserted else { return }
        defer { busy.remove(avd) }
        message = nil
        if let why = await phones.connect(avd) { message = Message(avd: avd, text: why, asks: false) }
    }

    // MARK: Windows

    func windowOpened(_ avd: String, close: @escaping () -> Void) {
        shown.insert(avd)
        DeviceArt.keep(for: self)
        self.close[avd] = close
        remember(avd)
        // Its polling may have ended with the panel.
        if isHere { poll() }
    }

    func closeWindow(of avd: String) { close[avd]?() }

    func windowClosed(_ avd: String) {
        shown.remove(avd)
        close[avd] = nil
        logsForAgent.remove(avd)
        dropLog(of: avd)
        if shown.isEmpty { DeviceArt.letGo(of: self) }
    }

    // MARK: Logs

    /// Kept while the device's window or its log window is open, so one can close and the other go on.
    func log(of avd: String) -> DeviceLog {
        if let log = logs[avd] { return log }
        let log = DeviceLog()
        logs[avd] = log
        return log
    }

    func wantsLog(of avd: String) -> Bool { logsShown.contains(avd) || logsForAgent.contains(avd) }

    func logOpened(_ avd: String) {
        logsShown.insert(avd)
        screens[avd]?.askForLogs()
    }

    func logClosed(_ avd: String) {
        logsShown.remove(avd)
        screens[avd]?.askForLogs()
        dropLog(of: avd)
    }

    func agentReadsLog(of avd: String) {
        logsForAgent.insert(avd)
        screens[avd]?.askForLogs()
    }

    func agentsLeft() {
        let read = logsForAgent
        logsForAgent = []
        for avd in read { screens[avd]?.askForLogs() }
    }

    private func dropLog(of avd: String) {
        if !shown.contains(avd), !logsShown.contains(avd) { logs[avd] = nil }
    }

    private func remember(_ avd: String) {
        made.removeAll { $0 == avd }
        recent = Array(([avd] + recent.filter { $0 != avd }).prefix(8))
        UserDefaults.standard.set(recent, forKey: recentKey)
    }
}
