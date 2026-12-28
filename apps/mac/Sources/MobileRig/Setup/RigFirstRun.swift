import MobileRigSetup
import Observation
import SwiftUI

/// The first run on the rig: what needs the person, then pairing, then steps that need nobody.
@Observable
final class RigFirstRun {
    enum Page: Equatable {
        case needs
        /// Open, and no Mac has asked yet.
        case open(until: Date)
        case code(mac: String, triesLeft: Int, wasWrong: Bool, until: Date)
        case closed(title: String, why: String)
        case paired(String)
        case working
        case home
    }

    enum Need { case password, terms, login }

    /// Nil while it looks for the first time.
    var page: Page?
    var done: Set<Need> = []
    var steps = RigSetup.steps
    /// Why the last thing the person asked for did not work.
    var problem: String?
    var isAsking = false
    var macs: [String] = []
    /// What each paired Mac calls itself.
    var computers: [String: String] = [:]
    var title: String { Host.current().localizedName ?? Self.name }
    func title(of mac: String) -> String { computers[mac] ?? mac }
    var isServerUp = false
    var isCabled = true
    var typed = ""
    /// Set while pairing is being opened, so a second press does nothing.
    var isOpening = false
    /// Set up from start to finish once: what is wrong later is the cable or the server, not the setup.
    var isFinished = false
    /// The build user is there to ask. The system step alone can't say so: it also wants the cable's address.
    var isReady: Bool { isFinished || done.contains(.password) }
    var isFileVaultOn = false
    var stats: HostStats?
    private(set) var load = MacLoad()
    /// Pages that say how busy this Mac is. For the others macmon is left alone.
    @ObservationIgnored private var loadWatchers = 0
    var idleMinutes = 30
    /// What the server says of itself; nil before it has.
    var server: RigSetup.ServerState?
    var isPaused = false
    private(set) var isPausing = false
    /// The server also listens on this Mac's Wi-Fi.
    var isWireless = false
    private(set) var isKilling = false
    var killProblem: String?
    /// Nil before it has been looked at.
    var xcode: RigSetup.Xcode?

    private static let finished = "rigFinished"
    /// Pairing was opened here, so this Mac is a rig even before its setup has started.
    static let openedPairing = "rigOpenedPairing"

    /// The rig's name on its Macs.
    static let name = "rig-alpha"
    @ObservationIgnored let setup = RigSetup(parts: Bundle.main.resourceURL!.appending(path: "Rig"), rig: name)
    @ObservationIgnored private var pairing: RigPairing?
    @ObservationIgnored private var steering: Task<Void, Never>?
    @ObservationIgnored private var confirming: Task<Void, Never>?

    /// Without looking, the pages can be drawn in any state.
    @ObservationIgnored private let looks: Bool
    init(looks: Bool = true) {
        self.looks = looks
        isFinished = looks && UserDefaults.standard.bool(forKey: Self.finished)
    }

    /// Keeps looking: Remote Login is switched on in System Settings, not here.
    func watch() async {
        guard looks else { return }
        let clock = ContinuousClock()
        var asked: ContinuousClock.Instant?
        while !Task.isCancelled {
            // Asking Xcode is slow, and it changes rarely: again soon only while setup waits for the person.
            if asked.map({ clock.now - $0 > (page == .home ? .seconds(600) : .seconds(30)) }) ?? true {
                (isFileVaultOn, xcode) = (await RigSetup.isFileVaultOn(), await RigSetup.xcodeNow())
                asked = clock.now
            }
            await look()
            if page == nil {
                // Paired and confirmed, but the steps did not finish: they go on from there.
                page = rest
                if page == .needs, done.count == 3, RigSetup.isConfirmed() { start() }
            }
            // Each look starts a dozen tools, and once set up what is done here shows at once anyway.
            let awaitsLoad = loadWatchers > 0 && load.hardware == nil && !load.lacksMacmon
            try? await Task.sleep(for: page != .home ? .seconds(2) : awaitsLoad ? .seconds(1) : .seconds(5))
        }
    }

    func watchLoad() async {
        loadWatchers += 1
        defer { loadWatchers -= 1 }
        while !Task.isCancelled { try? await Task.sleep(for: .seconds(3600)) }
    }

    /// The first time without macmon, whose sample takes half a second.
    private func lookAtLoad(isReady: Bool) async {
        let asks = isReady && loadWatchers > 0 && stats != nil
        let now = await HostStats.now(isReady: isReady, withHardware: asks)
        stats = now
        load.add(now.memory, now.hardware, asked: asks)
    }

    private func look() async {
        async let login = RigDoor.isRemoteLoginOn()
        async let up = RigSetup.isServerUp()
        let system = await setup.isSystemReady()
        var now: Set<Need> = AndroidTerms.areAccepted() ? [.terms] : []
        if system { now.insert(.password) }
        if await login { now.insert(.login) }
        if !system, problem == nil, case .failed(let why) = await RigSetup.toolsNow() { problem = "\(why). Press Allow to try again." }
        // Not before the password: every refused sudo goes into the system's log.
        let changed = changes
        let isReady = system || isFinished
        let notes = isReady ? await RigSetup.notes() : .init()
        (done, macs, isServerUp) = (now, notes.macs, await up)
        if isReady { computers = notes.names }
        isCabled = await Bridge.state().isConnected
        await lookAtLoad(isReady: isReady)
        // Read before a change that was made meanwhile, they would put the old value back until the next look.
        if isReady, changes == changed, changes.begun == changes.ended {
            (idleMinutes, server, isPaused, isWireless) = (notes.idleMinutes, notes.server, notes.isPaused, notes.isWireless)
        }
    }

    /// How many changes were made on this page.
    @ObservationIgnored private var changes = (begun: 0, ended: 0)

    func setWireless(_ on: Bool) async {
        changes.begun += 1
        defer { changes.ended += 1 }
        isWireless = on
        killProblem = nil
        do { try await RigSetup.setWireless(on) } catch { killProblem = error.localizedDescription }
        isWireless = await RigSetup.isWireless()
    }

    func setPaused(_ paused: Bool) async {
        guard !isPausing else { return }
        isPausing = true
        changes.begun += 1
        defer {
            isPausing = false
            changes.ended += 1
        }
        killProblem = nil
        do { try await RigSetup.setPaused(paused) } catch { killProblem = error.localizedDescription }
        isPaused = await RigSetup.isPaused()
    }

    func killDevices() async {
        guard !isKilling else { return }
        isKilling = true
        defer { isKilling = false }
        killProblem = nil
        let wasUp = isServerUp
        do { try await Reset.killDevices() } catch { killProblem = error.localizedDescription }
        await lookAtLoad(isReady: true)
        // The server went too, and launchd takes some 10 s to start it: no trouble until it stays away.
        let clock = ContinuousClock(), end = clock.now + .seconds(15)
        repeat {
            isServerUp = await RigSetup.isServerUp()
            if isServerUp || !wasUp { break }
            try? await Task.sleep(for: .seconds(1))
        } while clock.now < end
    }

    func setIdle(_ minutes: Int) {
        idleMinutes = minutes
        changes.begun += 1
        // Not saved, the next look shows the old time again.
        Task {
            try? await RigSetup.setIdleMinutes(minutes)
            changes.ended += 1
        }
    }

    /// Where a cancelled pairing goes back to.
    var rest: Page { isFinished || (!macs.isEmpty && isServerUp) ? .home : .needs }

    func prepareSystem() async {
        guard !isAsking else { return }
        isAsking = true
        defer { isAsking = false }
        problem = nil
        do { try await setup.prepareSystem() } catch is CancellationError {} catch { problem = error.localizedDescription }
        await look()
        // Paired and confirmed before the download failed: on with the steps, with no second pairing.
        if page == .needs, done.count == 3, RigSetup.isConfirmed() { start() }
    }

    func accept(_ terms: [AndroidTerms]) {
        do { try AndroidTerms.accept(terms) } catch { problem = error.localizedDescription }
        if AndroidTerms.areAccepted() { done.insert(.terms) }
    }

    // MARK: Pairing

    func openPairing() async {
        guard !isOpening else { return }
        isOpening = true
        confirming?.cancel()
        await stopPairing()
        problem = nil
        typed = ""
        RigSetup.forgetConfirmation()
        UserDefaults.standard.set(true, forKey: Self.openedPairing)
        do {
            let pairing = try await RigDoor().open(as: Self.name)
            (self.pairing, isOpening) = (pairing, false)
            let until = Date.now + Double(Pairing.window.components.seconds)
            page = .open(until: until)
            for await event in pairing.events { heard(event, until) }
        } catch {
            isOpening = false
            page = .closed(title: "Pairing did not open", why: error.localizedDescription)
        }
    }

    private func heard(_ event: RigPairing.Event, _ until: Date) {
        switch event {
        case .asks(let mac, let left, let wasWrong):
            if !wasWrong { typed = "" }
            page = .code(mac: mac, triesLeft: left, wasWrong: wasWrong, until: until)
        case .waiting: page = .open(until: until)
        case .ended(.paired(let mac)): letIn(mac)
        case .ended(.expired): page = .closed(title: "Pairing closed", why: "It stays open for 2 minutes. Nothing was saved on either Mac.")
        case .ended(.tooManyTries): page = .closed(title: "Too many tries", why: "Pairing closed after 3 of them. Nothing was saved on either Mac.")
        case .ended(.failed(let why)): page = .closed(title: "Not paired", why: why)
        // The page that stopped it says where to go.
        case .ended(.stopped): break
        }
    }

    /// Setup starts once the person has confirmed on the Mac, also with the panel closed here.
    private func letIn(_ mac: String) {
        page = .paired(mac)
        confirming?.cancel()
        confirming = Task {
            while !Task.isCancelled {
                if RigSetup.isConfirmed() { return start() }
                try? await Task.sleep(for: .seconds(1))
            }
        }
    }

    func typeCode() async {
        guard typed.count == 6 else { return }
        await pairing?.type(typed)
    }

    /// The Mac that got in, if it was already being let in when this was asked.
    @discardableResult
    func stopPairing() async -> String? {
        let ending = await pairing?.stop()
        pairing = nil
        guard case .paired(let mac) = ending else { return nil }
        return mac
    }

    func cancelPairing() async {
        if let mac = await stopPairing() { letIn(mac) } else { page = rest }
    }

    // MARK: The steps

    /// - Parameter mayAsk: the person pressed a button, so macOS may ask for the password again.
    func start(mayAsk: Bool = false) {
        guard steering == nil else { return }
        page = .working
        steps = RigSetup.steps
        Role.rig.save()
        steering = Task {
            let ok = await setup.run(mayAsk: mayAsk) { now in Task { @MainActor in self.steps = now } }
            steering = nil
            guard ok else {
                // Check again, called off: this rig works as it did, so back to its page and not to a half-done setup.
                if isFinished, !steps.contains(where: { $0.state == .failed }) { page = .home }
                return
            }
            isFinished = true
            UserDefaults.standard.set(true, forKey: Self.finished)
            await look()
            page = .home
        }
    }

    func pause() { steering?.cancel() }
    var isGoing: Bool { steps.contains { $0.state == .going } }
}
