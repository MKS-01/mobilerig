import MobileRigSetup
import MobileRigShared
import MobileRigShell
import MobileRigStream
import Observation
import SwiftUI
import UserNotifications

/// Pairing, on the Mac the person works on. Nothing is saved before they have confirmed.
@Observable
final class MacSetup {
    enum Page: Equatable {
        case noCable
        case noAddress
        /// The cable is there; the rig has not opened pairing.
        case looking
        case code(String, until: Date)
        case confirm
        case finishing
        case ready
        case stopped(String)
        /// Paired, but the rig will not take this Mac, so nothing is left to wait for.
        case turnedAway(String)
    }

    var page = Page.looking
    /// The rig's own steps, once it has started them.
    var steps: [SetupStep] = []
    var rigName = "The rig"
    /// Why the last thing the person asked for did not work.
    var problem: String?
    private(set) var isWorking = false

    /// Past the code: closing the panel must not lead back to the first page.
    var isUnderWay: Bool {
        switch page {
        case .confirm, .finishing, .ready, .turnedAway: true
        case .noCable, .noAddress, .looking, .code, .stopped: false
        }
    }

    @ObservationIgnored private let trust = RigTrust()
    @ObservationIgnored private var session: MacPairing?
    @ObservationIgnored private var key: RigTrust.Key?
    @ObservationIgnored private var name = ""
    @ObservationIgnored private var following: Task<Void, Never>?
    /// Without looking, the pages can be drawn in any state.
    @ObservationIgnored private let looks: Bool

    /// The rig that said yes but is not ready yet, so a restart of the app goes on with it.
    static let unfinished = "unfinishedRig"
    init(looks: Bool = true) {
        self.looks = looks
        if looks, Role.saved != .rig, let rig = UserDefaults.standard.string(forKey: Self.unfinished), Pairing.isCallsign(rig) {
            (rigName, page) = (rig, .finishing)
        }
    }

    /// What the panel says elsewhere about a setup that goes on, or ended with something to read. Nil for none.
    var note: (title: String, detail: String?, isBad: Bool)? {
        let name = RigModel.shownName(of: rigName)
        switch page {
        case .finishing where steps.contains { $0.state == .failed }: return ("Setting up \(name)", "One step did not work", true)
        case .finishing: return ("Setting up \(name)", steps.isEmpty ? "Waiting for the rig to start" : steps.place, false)
        case .turnedAway: return ("\(name) was not set up", "It has no room for this Mac", true)
        default: return nil
        }
    }

    /// At launch: a setup the last one left goes on, whether or not its page is ever opened.
    func resume(for rig: RigModel) { if looks, page == .finishing { follow(for: rig) } }

    /// When the panel opens: goes on where it was, or looks for a rig.
    func begin(for rig: RigModel) async {
        guard looks else { return }
        switch page {
        case .confirm, .ready, .turnedAway: break
        case .finishing: follow(for: rig)
        default:
            page = .looking
            problem = nil
            await pair()
        }
    }

    /// Looks for the rig until there is a code, then waits for the rig to say how it went.
    private func pair() async {
        do {
            let name = trust.callsign ?? RigTrust.newCallsign()
            let key = try await trust.key(for: RigModel.savedName)
            guard let mac = PairMac(name: name, sshKey: key.line) else { throw Shell.Failure("This Mac's SSH key can't be used for pairing.") }
            (self.name, self.key) = (name, key)
            let session = try await find(as: mac)
            self.session = session
            rigName = session.rig.name
            page = .code(session.code, until: .now + Double(Pairing.window.components.seconds))
            let result = try await session.result()
            page = result.ok ? .confirm : .stopped(result.text)
        } catch is CancellationError {
            session?.close()
        } catch {
            guard !Task.isCancelled else { return session?.close() ?? () }
            page = .stopped(error.localizedDescription)
        }
    }

    private func find(as mac: PairMac) async throws -> MacPairing {
        while true {
            try Task.checkCancellation()
            let cable = await Bridge.state()
            if !cable.isConnected {
                page = .noCable
            } else if !cable.isMacSide {
                page = .noAddress
            } else {
                page = .looking
                do { return try await MacPairing.start(at: Endpoints.Address.rig, as: mac) } catch MacPairing.Problem.notOpen {}
            }
            try await Task.sleep(for: .seconds(1))
        }
    }

    func setAddress() async {
        guard !isWorking else { return }
        isWorking = true
        defer { isWorking = false }
        problem = nil
        do { try await Bridge.setAddress(Endpoints.Address.mac) } catch is CancellationError {} catch { problem = error.localizedDescription }
    }

    /// The person saw "Paired" on the rig's own screen.
    func confirm(for rig: RigModel) async {
        guard let session, let key, !isWorking else { return }
        isWorking = true
        defer { isWorking = false }
        do {
            try trust.save(session.rig, key: key, as: name)
            try await RigSetup.confirm(on: session.rig.name)
            UserDefaults.standard.set(rigName, forKey: Self.unfinished)
            page = .finishing
            follow(for: rig)
        } catch { page = .stopped(error.localizedDescription) }
    }

    func refuse() {
        session?.close()
        page = .stopped("Nothing was saved on this Mac. If the rig refused the code, something between the two Macs may be interfering.")
    }

    /// Not tied to the panel, which may close: the rig needs this Mac's certificate before its server starts.
    private func follow(for rig: RigModel) {
        guard following == nil else { return }
        following = Task {
            // Asked while the person is here; the answer is not waited for.
            Task { _ = try? await UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound]) }
            let isIn = await finish()
            guard !Task.isCancelled else { return }
            following = nil
            UserDefaults.standard.removeObject(forKey: Self.unfinished)
            guard isIn else { return }
            Role.mac.save()
            rig.use(rigName)
            page = .ready
            await sayReady()
        }
    }

    /// Setup takes a while and the panel may be closed, so its end is said aloud.
    private func sayReady() async {
        let note = UNMutableNotificationContent()
        note.title = "\(RigModel.shownName(of: rigName)) is ready"
        note.body = "Open MobileRig to boot your first device."
        note.sound = .default
        try? await UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: "rig-ready", content: note, trigger: nil))
    }

    /// Swaps certificates as soon as the rig can hold them, and ends when its server answers, or with
    /// false when the rig will not take this Mac.
    private func finish() async -> Bool {
        var isPinned = false
        while !Task.isCancelled {
            var why: String?
            do {
                let now = try await RigSetup.progress(on: rigName)
                // Given up while asking: nothing is written back.
                if Task.isCancelled { break }
                if let now { steps = now }
                if !isPinned, await RigSetup.canPin(on: rigName) {
                    try await trust.pin(rigName)
                    isPinned = true
                }
            } catch let full as RigTrust.Full {
                page = .turnedAway(full.localizedDescription)
                return false
            } catch { why = error.localizedDescription }
            if isPinned {
                do {
                    let link = try await RigLink.paired(with: rigName)
                    if (try? await link.devices()) != nil { return true }
                    // The rig's own final check has seen its server listen, so waiting alone will not do.
                    if why == nil, steps.isDone {
                        why = "\(RigModel.shownName(of: rigName))’s server isn’t answering on the cable. Its log on the rig is /var/mobilerig/mobilerigd.log."
                    }
                } catch { why = why ?? error.localizedDescription }
            }
            if !Task.isCancelled { problem = why }
            try? await Task.sleep(for: .seconds(2))
        }
        return false
    }

    /// The way out of a setup that can't go on: the next launch does not return to it.
    func abandon() {
        following?.cancel()
        following = nil
        UserDefaults.standard.removeObject(forKey: Self.unfinished)
        (steps, problem, page) = ([], nil, .looking)
    }
}

struct MacSetupPages: View {
    let rig: RigModel
    let model: MacSetup
    let back: () -> Void
    /// To this Mac's own devices while the rig sets up. Nil in the first run, which has none yet.
    let leave: (() -> Void)?
    let done: () -> Void
    @State private var attempt = 0

    var body: some View {
        Group {
            switch model.page {
            case .finishing: finishing
            // Straight on to a device: that is what the setup was for.
            case .ready: Color.clear.frame(width: 344, height: 1).onAppear(perform: done)
            case .turnedAway: page
            default: page.holdsPanel()
            }
        }
        .task(id: attempt) { await model.begin(for: rig) }
    }

    @ViewBuilder private var page: some View {
        switch model.page {
        case .noCable:
            sign("Can’t see the rig", "Plug a Thunderbolt 4 cable into both Macs, then open the app on the rig.", "cable.connector") {
                Button("Back", action: back)
                Spacer()
                Text("Still looking").foregroundStyle(.secondary)
            }
        case .noAddress:
            sign(
                model.problem == nil ? "Set up the cable" : "The address was not set",
                model.problem ?? "This Mac needs an address on the Thunderbolt cable. macOS asks for your password.",
                "cable.connector", model.problem == nil ? .blue : .orange
            ) {
                Button("Back", action: back)
                Spacer()
                if model.isWorking { ProgressView().controlSize(.small) }
                Button("Set address…") { Task { await model.setAddress() } }.disabled(model.isWorking)
            }
        case .looking:
            sign("Now the other Mac", "Open the app on it and pick “I have a spare Mac too”, then “This is the spare one”. Go on until it asks for a code.", "macmini", .blue) {
                Button("Back", action: back)
                Spacer()
                ProgressView().controlSize(.small)
                Text("Looking").foregroundStyle(.secondary)
            }
        case .code(let code, let until):
            PanelPage(title: "Type this on the rig", detail: "Stays open while you walk over", symbol: "laptopcomputer") {
                VStack(spacing: 12) {
                    CodeBoxes(code: code)
                    TimeLeft(until: until)
                    Text("It proves that both Macs are yours.").foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 10)
            } foot: {
                Button("Cancel", action: back)
                Spacer()
                Text("Waiting for the rig").foregroundStyle(.secondary)
            }
        case .confirm:
            sign("Does the rig say Paired?", "Look at its screen. If it says anything else, stop here and nothing is saved.", "macmini", .blue) {
                Button("No, stop") { model.refuse() }
                Spacer()
                Button("Yes, it does") { Task { await model.confirm(for: rig) } }.disabled(model.isWorking)
            }
        case .turnedAway(let why):
            sign("\(RigModel.shownName(of: model.rigName)) has no room", why, "exclamationmark.triangle") {
                Button("Back") {
                    model.page = .looking
                    back()
                }
            }
        case .stopped(let why):
            sign("Not paired", why, "exclamationmark.triangle") {
                Button("Back", action: back)
                Spacer()
                Button("Try again") { attempt += 1 }
            }
        case .finishing, .ready: EmptyView()
        }
    }

    private func sign(
        _ title: String, _ words: String, _ symbol: String, _ colour: Color = .orange, @ViewBuilder buttons: () -> some View
    ) -> some View {
        PanelPage(title: "Set up", detail: "This Mac", symbol: "laptopcomputer") {
            PanelSign(title: title, line: words, symbol: symbol, colour: colour)
        } foot: { buttons() }
    }

    private var finishing: some View {
        let hasFailed = model.steps.contains { $0.state == .failed }
        let name = RigModel.shownName(of: model.rigName)
        return PanelPage(title: hasFailed ? "One step did not work" : "Setting up \(name)", detail: hasFailed ? "Setting up \(name)" : model.steps.place, back: leave) {
            if model.steps.isEmpty {
                HStack(spacing: 10) {
                    ProgressView().controlSize(.small)
                    Text(model.problem ?? "Waiting for the rig to start").foregroundStyle(.secondary)
                }
            } else {
                SetupSteps(steps: model.steps)
                if let problem = model.problem { Text(problem).foregroundStyle(.secondary) }
            }
            Text(hasFailed ? "Go to the rig and press Try again there. What is done stays done."
                : "Close it and keep working. A notification says when the rig is ready.")
                .font(.subheadline).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        } foot: {
            // Always there: a rig that was quit or never started says nothing at all.
            Button("Start over") {
                model.abandon()
                back()
            }
        }
    }
}
