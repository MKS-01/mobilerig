import MobileRigSetup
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
    var turnedAway: String? { if case .turnedAway(let why) = page { why } else { nil } }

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
        if looks, Role.saved == nil, let rig = UserDefaults.standard.string(forKey: Self.unfinished), Pairing.isCallsign(rig) {
            (rigName, page) = (rig, .finishing)
        }
    }

    /// When the window opens: goes on where it was, or looks for a rig.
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
            } else if cable.address == nil {
                page = .noAddress
            } else {
                page = .looking
                do { return try await MacPairing.start(at: Bridge.rigAddress, as: mac) } catch MacPairing.Problem.notOpen {}
            }
            try await Task.sleep(for: .seconds(1))
        }
    }

    func setAddress() async {
        guard !isWorking else { return }
        isWorking = true
        defer { isWorking = false }
        problem = nil
        do { try await Bridge.setAddress(Bridge.macAddress) } catch is CancellationError {} catch { problem = error.localizedDescription }
    }

    /// The person saw "Paired" on the rig's own screen.
    func confirm(for rig: RigModel) async {
        guard let session, let key, !isWorking else { return }
        isWorking = true
        defer { isWorking = false }
        do {
            try trust.save(session.rig, at: Bridge.rigAddress, key: key, as: name)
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

    /// Not tied to the window, which may close: the rig needs this Mac's certificate before its server starts.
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

    /// Setup takes a while and its window may be closed, so its end is said aloud.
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
            do {
                let now = try await RigSetup.progress(on: rigName)
                // Given up while asking: nothing is written back.
                if Task.isCancelled { break }
                if let now { steps = now }
                if !isPinned, await RigSetup.canPin(on: rigName) {
                    try await trust.pin(rigName)
                    isPinned = true
                }
                problem = nil
            } catch let full as RigTrust.Full {
                page = .turnedAway(full.localizedDescription)
                return false
            } catch { if !Task.isCancelled { problem = error.localizedDescription } }
            if isPinned, let link = try? await RigLink.paired(with: rigName), (try? await link.devices()) != nil { return true }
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
    @State private var attempt = 0
    @Environment(\.dismissWindow) private var dismissWindow
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        page.task(id: attempt) { await model.begin(for: rig) }
    }

    @ViewBuilder private var page: some View {
        switch model.page {
        case .noCable:
            message("Can't see the rig", "Plug a Thunderbolt 4 cable into both Macs, then open the app on the rig.", "cable.connector", .orange) {
                Button("Back", action: back)
                Spacer()
                Text("Still looking").foregroundStyle(.secondary)
            }
        case .noAddress:
            message(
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
            message("Now the other Mac", "Open the app on it, pick “The spare one”, and go on until it asks for a code.", "macmini", .blue) {
                Button("Back", action: back)
                Spacer()
                ProgressView().controlSize(.small)
                Text("Looking for the rig").foregroundStyle(.secondary)
            }
        case .code(let code, let until):
            SetupPage(title: "Type this on the rig", words: "It proves that both Macs are yours.") {
                VStack(spacing: 18) {
                    CodeBoxes(code: code)
                    TimeLeft(until: until)
                }
            } buttons: {
                Button("Cancel", action: back)
                Spacer()
                Text("Waiting for the rig").foregroundStyle(.secondary)
            }
        case .confirm:
            message("Does the rig say Paired?", "Look at its screen. If it says anything else, stop here and nothing is saved.", "macmini", .blue) {
                Button("No, stop") { model.refuse() }
                Spacer()
                Button("Yes, it does") { Task { await model.confirm(for: rig) } }.disabled(model.isWorking)
            }
        case .finishing: finishing
        case .ready: ready
        case .turnedAway(let why):
            message("\(RigModel.shownName(of: model.rigName)) has no room", why, "exclamationmark.triangle", .orange) {
                Button("Back") {
                    model.page = .looking
                    back()
                }
                Spacer()
            }
        case .stopped(let why):
            message("Not paired", why, "exclamationmark.triangle", .orange) {
                Button("Back", action: back)
                Spacer()
                Button("Try again") { attempt += 1 }
            }
        }
    }

    private var finishing: some View {
        let hasFailed = model.steps.contains { $0.state == .failed }
        return SetupPage(
            title: hasFailed ? "One step did not work" : "Setting up \(RigModel.shownName(of: model.rigName))",
            words: hasFailed ? "Go to the rig and press Try again there." : "Nothing here needs you. You can close this window and keep working.",
            isCentred: false
        ) {
            VStack(spacing: 0) {
                if model.steps.isEmpty {
                    VStack(spacing: 14) {
                        ProgressView()
                        Text(model.problem ?? "Waiting for the rig to start").foregroundStyle(.secondary).multilineTextAlignment(.center)
                    }
                    .frame(maxHeight: .infinity)
                } else {
                    SetupSteps(steps: model.steps)
                    if let problem = model.problem {
                        Text(problem).foregroundStyle(.secondary).frame(maxWidth: .infinity, alignment: .leading).padding(.top, 8)
                    }
                    Spacer(minLength: 0)
                }
            }
            .padding(.top, 18)
        } buttons: {
            VStack(spacing: 8) { StayToggles() }.fixedSize()
            Spacer()
            // Always there: a rig that was quit or never started says nothing at all.
            Button("Start over") {
                model.abandon()
                back()
            }
        }
    }

    /// Straight on to a device: that is what the setup was for.
    private var ready: some View {
        let first = rig.off.first
        return message(
            first == nil ? "\(rig.title) is ready" : "Boot your first device",
            first.map { "\(rig.title) is ready. \($0.name) opens in its own window." } ?? "Its devices are in the menu bar and in the All devices window.",
            "checkmark", .green
        ) {
            if first == nil { Spacer() }
            Button("Show all devices") { leave(for: "all") }
            if let first {
                Spacer()
                Button("Boot \(first.name)") {
                    leave(for: "all")
                    openWindow(id: "device", value: first.avd)
                    Task { await rig.start(first.avd) }
                }
            }
        }
        .task { await rig.watch() }
    }

    private func leave(for window: String) {
        openWindow(id: window)
        dismissWindow(id: "setup")
    }

    private func message(
        _ title: String, _ words: String, _ symbol: String, _ colour: Color, @ViewBuilder buttons: () -> some View
    ) -> some View {
        MessagePage(title: title, words: words, symbol: symbol, colour: colour, buttons: buttons)
    }
}

/// A page that says one thing.
struct MessagePage<Buttons: View>: View {
    let title: String
    let words: String
    let symbol: String
    let colour: Color
    @ViewBuilder let buttons: Buttons

    var body: some View {
        VStack(spacing: 0) {
            VStack(spacing: 18) {
                SetupSign(symbol: symbol, colour: colour)
                VStack(spacing: 6) {
                    Text(title).font(.title.weight(.bold)).accessibilityAddTraits(.isHeader)
                    Text(words).foregroundStyle(.secondary).multilineTextAlignment(.center).frame(maxWidth: 400)
                        .fixedSize(horizontal: false, vertical: true).textSelection(.enabled)
                }
            }
            .frame(maxHeight: .infinity)
            HStack(spacing: 10) { buttons }
                .buttonStyle(.bordered)
                .buttonBorderShape(.capsule)
                .controlSize(.large)
                .frame(minHeight: 30)
        }
        .padding(.init(top: 44, leading: 36, bottom: 28, trailing: 36))
    }
}

/// What the menu bar icon opens until the rig is ready.
struct SettingUpPanel: View {
    let model: MacSetup
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 12) {
                Image(systemName: "macmini").font(.title3).frame(width: 24).accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 1) {
                    Text(RigModel.shownName(of: model.rigName)).font(.headline)
                    Text(model.turnedAway == nil ? "Setting up · \(model.steps.place)" : "Has no room for this Mac")
                        .font(.subheadline).foregroundStyle(.secondary).monospacedDigit()
                }
            }
            if let why = model.turnedAway {
                Text(why).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            } else {
                DoneBar(done: model.steps.done)
                Text("You can close this and keep working. A notification says when the rig is ready.")
                    .foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            Divider()
            StayToggles()
            Divider()
            Button(model.turnedAway == nil ? "Show steps" : "Show why") {
                openWindow(id: "setup")
                NSApp.activate()
            }
            .buttonBorderShape(.capsule)
        }
        .padding(16)
        .frame(width: 344)
    }
}
