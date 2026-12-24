import CoreGraphics
import Foundation
import MobileRigSetup
import MobileRigStream
import Observation

/// The rig and its devices, as the menu bar panel and the windows show them.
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

    /// `open MobileRig.app --args -rig rig-bravo` picks another rig.
    private(set) var name = savedName
    /// What System Settings calls the rig. The callsign stays its identity, in keys and logs.
    private(set) var computer = UserDefaults.standard.string(forKey: "computer.\(savedName)")
    var title: String { Self.typed(rigNickname) ?? computer ?? name }
    /// Set by the gear and ⌘, ; the All devices window takes it and shows its Settings page.
    var askedForSettings = false
    /// Set by the panel's Add a project; the window asks for the folder, and says if it did not work.
    var askedToAddProject = false
    /// Names typed in Settings, for this Mac's screen only; empty keeps the system's.
    var rigNickname = UserDefaults.standard.string(forKey: "nickname.rig") ?? "" {
        didSet { UserDefaults.standard.set(rigNickname, forKey: "nickname.rig") }
    }
    var nickname = UserDefaults.standard.string(forKey: "nickname") ?? "" {
        didSet { UserDefaults.standard.set(nickname, forKey: "nickname") }
    }
    /// The newest activity entry at the last Clear, by the rig's clock. The rig's log itself is never cut.
    var activityClearedUpTo = UserDefaults.standard.double(forKey: "activityClearedUpTo") {
        didSet { UserDefaults.standard.set(activityClearedUpTo, forKey: "activityClearedUpTo") }
    }

    static func typed(_ name: String) -> String? {
        let name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        return name.isEmpty ? nil : name
    }
    @ObservationIgnored private var hasAskedName = false

    /// A Mac as the screen names it: this one by its own name, another by its callsign.
    func title(of mac: String) -> String {
        mac == callsign ? myTitle : status?.peers.first { $0.name == mac }?.computer ?? mac
    }
    /// For words shown where no model is at hand, such as a dialog's.
    static func shownName(of rig: String) -> String {
        typed(UserDefaults.standard.string(forKey: "nickname.rig") ?? "") ?? UserDefaults.standard.string(forKey: "computer.\(rig)") ?? rig
    }
    func title(of peer: RigStatus.Peer) -> String {
        peer.name == callsign ? myTitle : peer.computer ?? peer.name
    }
    var myTitle: String { Self.typed(nickname) ?? Host.current().localizedName ?? "This Mac" }
    static var savedName: String {
        // One named at launch is meant, pinned or not.
        if let named = UserDefaults.standard.volatileDomain(forName: UserDefaults.argumentDomain)["rig"] as? String { return named }
        let saved = UserDefaults.standard.string(forKey: "rig")
        return RigTrust().rig(preferred: saved) ?? saved ?? "rig-alpha"
    }

    /// False on a Mac used on its own: nothing is asked of a rig it never had.
    private(set) var hasRig = RigModel.isPaired
    private static var isPaired: Bool {
        UserDefaults.standard.volatileDomain(forName: UserDefaults.argumentDomain)["rig"] != nil
            || RigTrust().rig(preferred: UserDefaults.standard.string(forKey: "rig")) != nil
    }

    /// Why this Mac can't even try the rig (not paired, for one), or nil.
    private(set) var problem: String?
    /// Nil until the first answer.
    private(set) var isAnswering: Bool?
    /// The problem is the rig's version, which setting up again would not mend.
    private(set) var needsUpdate = false
    /// Someone at the rig paused it: it takes no boot, build or install.
    var isPaused: Bool { isAnswering == true && activity?.paused == true }
    /// Nothing on the rig was booted or opened from this Mac yet.
    var isFirstRun: Bool { !devices.isEmpty && running.allSatisfy(\.isPhone) && !devices.contains { recent.contains($0.avd) } }
    private(set) var devices: [RigDevice] = []
    /// Devices being made on the rig, whichever Mac asked.
    private(set) var additions: [RigAddition] = []
    /// The device a delete was asked for, and what would go with it.
    var deleting: (device: RigDevice, takes: RigBelongings)?
    private(set) var activity: RigActivity?
    private(set) var message: Message?
    /// Which link this Mac is on, and how quick it is.
    private(set) var reach: RigReach?
    private(set) var status: RigStatus?
    private(set) var builds: [RigBuilds.Build] = []
    /// What the rig has the source of.
    private(set) var projects: [String] = []
    private(set) var hasProjectList = false
    /// Where each project is on this Mac, for those added here.
    private(set) var folders = UserDefaults.standard.dictionary(forKey: "projectFolders") as? [String: String] ?? [:]
    /// The project whose source is on its way to the rig.
    private(set) var sending: String?
    /// What the last send of a project left behind.
    private(set) var leftOut: [String: String] = [:]
    /// The last lines of the build that is going.
    private(set) var log: [String] = []
    /// Small pictures of the devices with a window open, by device.
    var pictures: [String: CGImage] = [:]
    /// Someone is looking at them.
    @ObservationIgnored var showsPictures = false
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

    /// This Mac's own Wi-Fi phones, which no rig is needed for.
    let phones = PhonesModel()
    let agent = AgentAccess()
    /// The device windows that are streaming, for the agent to use the one a person sees.
    @ObservationIgnored var screens: [String: DeviceModel] = [:]

    @ObservationIgnored private var link: RigLink?
    @ObservationIgnored private var logOf = (build: 0, next: 0)
    @ObservationIgnored private var watchers = 0
    /// How to close each open device window.
    @ObservationIgnored private var close: [String: () -> Void] = [:]
    @ObservationIgnored private var polling: Task<Void, Never>?
    @ObservationIgnored private var logs: [String: DeviceLog] = [:]
    @ObservationIgnored private var logsShown: Set<String> = []

    /// The rig itself has no rig to ask.
    init() {
        guard Role.saved != .rig else { return }
        poll()
        agent.start(with: self)
    }

    /// After pairing: the rig this Mac now belongs to.
    func use(_ rig: String) {
        UserDefaults.standard.set(rig, forKey: "rig")
        (name, link, problem, isAnswering, hasRig) = (rig, nil, nil, nil, true)
        needsUpdate = false
        (computer, hasAskedName) = (UserDefaults.standard.string(forKey: "computer.\(rig)"), false)
        poll()
    }

    // MARK: What to show

    var running: [RigDevice] { devices.filter { $0.state != .off } }

    /// Off devices, the ones used lately first.
    var off: [RigDevice] {
        let rank = Dictionary(uniqueKeysWithValues: recent.enumerated().map { ($1, $0) })
        return devices.filter { $0.state == .off }.enumerated()
            .sorted { (rank[$0.element.avd] ?? .max, $0.offset) < (rank[$1.element.avd] ?? .max, $1.offset) }
            .map(\.element)
    }

    func device(_ avd: String) -> RigDevice? { devices.first { $0.avd == avd } ?? phones.device(avd) }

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
        guard hasRig else { return }
        polling?.cancel()
        polling = Task { [weak self] in
            while !Task.isCancelled {
                await self?.refresh()
                guard let self else { return }
                try? await Task.sleep(for: watchers > 0 || !startingSince.isEmpty || additions.contains { $0.phase != .failed } ? .seconds(2) : .seconds(15))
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

    func refresh() async {
        do {
            let link = try await paired()
            // First, so another version is said as such and not as a reply that can't be read.
            let reach = try await link.reach()
            (problem, needsUpdate) = (nil, false)
            async let activity = try? link.activity()
            let list = try await link.devices(), devices = list.devices
            let now = await activity
            guard !Task.isCancelled else { return }
            self.devices = devices
            additions = list.additions
            self.activity = now
            self.reach = reach
            isAnswering = true
            if !hasAskedName, let status = try? await link.status() {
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
            isAnswering = false
            activity = nil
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

    private var oldServer: String { "The rig server on \(title) is too old for this. Update the app on both Macs." }

    /// Nil with the reason why there is none.
    func catalog() async -> (catalog: RigCatalog?, problem: String?) {
        do { return (try await paired().catalog(), nil) } catch let error as URLError where error.code == .badServerResponse {
            return (nil, oldServer)
        } catch { return (nil, "\(title) is not answering.") }
    }

    /// Nil when it is on its way, else why not.
    func add(_ new: RigNewDevice) async -> String? {
        guard let reply = try? await paired().add(new) else { return "\(title) did not take it. Check that it answers and that its app is up to date." }
        await refresh()
        poll()
        return reply.ok ? nil : reply.text
    }

    func cancel(_ addition: RigAddition) async {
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
            message = Message(avd: device.avd, text: "\(device.name) can't be deleted now. If it is still there, update the app on both Macs.", asks: false)
        } catch { message = Message(avd: device.avd, text: "\(title) is not answering.", asks: false) }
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
            message = Message(avd: avd, text: "\(title) is not answering.", asks: false)
        }
        await refresh()
        poll()
    }

    /// Asks again every second or so while the view that shows it is up.
    func watchStatus(every pause: Duration = .seconds(1.5)) async {
        await repeating(every: pause) { self.status = try await $0.status() }
    }

    /// Once, for a view that only needs to know whether there are any.
    func loadProjects() async {
        guard let now = try? await paired().builds() else { return }
        (projects, builds, hasProjectList) = (now.projects, now.builds, true)
    }

    func watchBuilds(every pause: Duration = .seconds(1.5)) async {
        await repeating(every: pause) { link in
            let now = try await link.builds()
            (self.projects, self.builds) = (now.projects, now.builds)
            guard let going = self.builds.first(where: { $0.status == .running }) else { return self.log = [] }
            if self.logOf.build != going.id { (self.logOf, self.log) = ((going.id, 0), []) }
            let from = self.logOf.next
            let new = try await link.log(ofBuild: going.id, from: from)
            // The panel and the window can both be asking; only the first answer counts.
            guard self.logOf == (going.id, from) else { return }
            self.logOf.next = new.next
            self.log = (self.log + new.lines).suffix(4)
        }
    }

    private func repeating(every pause: Duration, _ ask: (RigLink) async throws -> Void) async {
        while !Task.isCancelled {
            // The devices' own polling says when the rig is gone.
            if let link = try? await paired() { try? await ask(link) }
            try? await Task.sleep(for: pause)
        }
    }

    func cancel(_ build: RigBuilds.Build) async { _ = try? await paired().cancel(build: build.id) }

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
            return error.localizedDescription
        }
    }

    private func send(_ project: Project) async throws {
        guard sending == nil else { throw Shell.Failure("\(sending!) is still being sent.") }
        guard !isPaused else { throw Shell.Failure("\(title) is paused. Resume it there.") }
        sending = project.name
        defer { sending = nil }
        // A copy under a running build would change the files it is reading.
        let now = try await paired().builds()
        guard !now.builds.contains(where: { $0.project == project.name && $0.isGoing }) else {
            throw Shell.Failure("\(project.name) is being built. Wait for it, or stop it.")
        }
        let submodules = try await project.send(to: name)
        leftOut[project.name] = submodules.isEmpty ? nil : "Submodules are not sent: \(submodules.joined(separator: ", "))."
        if let now = try? await paired().builds() { (projects, builds) = (now.projects, now.builds) }
    }

    /// Hides what is listed now; nil when done.
    func clearActivity() async -> String? {
        guard let status = try? await paired().status() else { return "\(title) is not answering." }
        activityClearedUpTo = status.activity.compactMap { $0.time?.timeIntervalSince1970 }.max() ?? activityClearedUpTo
        return nil
    }

    /// Every project's finished builds; nil when done.
    func clearAllBuilds() async -> String? {
        guard let now = try? await paired().builds() else { return "\(title) is not answering." }
        for project in Set(now.builds.filter { !$0.isGoing }.map(\.project)).sorted() {
            if let why = await clearBuilds(of: project) { return why }
        }
        return nil
    }

    /// Nil when they are gone, else why not.
    func clearBuilds(of project: String) async -> String? {
        guard let reply = try? await paired().clearBuilds(of: project) else { return "\(title) is not answering." }
        if let now = try? await paired().builds() { (projects, builds) = (now.projects, now.builds) }
        return reply.ok ? nil : reply.text
    }

    /// Nil when it is queued, else why not. A project added here sends its latest changes first.
    func build(_ project: String) async -> String? {
        if let folder = folders[project] {
            do {
                let found = try Project(folder: URL(filePath: folder))
                guard found.name == project else { throw Shell.Failure("That folder now holds \(found.name). Add \(project)'s folder again.") }
                try await send(found)
            } catch {
                return error.localizedDescription
            }
        }
        guard let reply = try? await paired().build(project) else { return "\(title) is not answering." }
        if let now = try? await paired().builds() { (projects, builds) = (now.projects, now.builds) }
        return reply.ok ? nil : reply.text
    }

    /// One build at a time goes onto a device, whichever page asked.
    private(set) var installingBuild: Int?

    func install(_ build: RigBuilds.Build, on avd: String) async -> String {
        guard installingBuild == nil else { return "One app at a time" }
        installingBuild = build.id
        defer { installingBuild = nil }
        if device(avd)?.kind == .wifi { return await installOnPhone(build, on: avd) }
        return (try? await paired().install(build: build.id, on: avd))?.text ?? "\(title) is not answering."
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

    var linkName: String? { reach.map { $0.isThunderbolt ? "Thunderbolt" : "Network" } }

    /// "Thunderbolt · 2 ms", once the rig has answered.
    var linkText: String? {
        reach.map { "\(linkName ?? "") · \(max(1, Int($0.ms.rounded()))) ms" }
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
        self.close[avd] = close
        remember(avd)
    }

    func windowClosed(_ avd: String) {
        shown.remove(avd)
        close[avd] = nil
        pictures[avd] = nil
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
