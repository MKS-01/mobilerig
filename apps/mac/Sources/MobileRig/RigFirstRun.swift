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
    /// Names typed in this Mac's Settings, for its own screen.
    var nickname = UserDefaults.standard.string(forKey: "nickname") ?? "" {
        didSet { UserDefaults.standard.set(nickname, forKey: "nickname") }
    }
    var macNicknames = UserDefaults.standard.dictionary(forKey: "nickname.macs") as? [String: String] ?? [:] {
        didSet { UserDefaults.standard.set(macNicknames, forKey: "nickname.macs") }
    }
    var title: String { RigModel.typed(nickname) ?? Host.current().localizedName ?? Self.name }
    func title(of mac: String) -> String { RigModel.typed(macNicknames[mac] ?? "") ?? computers[mac] ?? mac }
    var isServerUp = false
    var isCabled = true
    var typed = ""
    /// Set while pairing is being opened, so a second press does nothing.
    var isOpening = false
    /// Set up from start to finish once: what is wrong later is the cable or the server, not the setup.
    var isFinished = false
    var servesNetwork = false
    var isFileVaultOn = false
    var stats: HostStats?
    var idleMinutes = 30
    /// What the server says of itself; nil before it has.
    var server: RigSetup.ServerState?
    var isPaused = false
    private(set) var isPausing = false
    private(set) var isKilling = false
    private(set) var killProblem: String?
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

    /// Without looking, the pages can be drawn in any state.
    @ObservationIgnored private let looks: Bool
    init(looks: Bool = true) {
        self.looks = looks
        isFinished = looks && UserDefaults.standard.bool(forKey: Self.finished)
    }

    /// Keeps looking: Remote Login is switched on in System Settings, not here.
    func watch() async {
        guard looks else { return }
        if !isFinished { servesNetwork = await RigSetup.servesNetworkNow() }
        var round = 0
        while !Task.isCancelled {
            // Asking Xcode is slow, and it changes rarely.
            if round % 15 == 0 { (isFileVaultOn, xcode) = (await RigSetup.isFileVaultOn(), await RigSetup.xcodeNow()) }
            round += 1
            await look()
            if page == nil {
                // Paired and confirmed, but the steps did not finish: they go on from there.
                page = rest
                if page == .needs, done.count == 3, RigSetup.isConfirmed() { start() }
            }
            try? await Task.sleep(for: .seconds(2))
        }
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
        (done, macs, isServerUp) = (now, system || isFinished ? await RigSetup.pairedMacs() : [], await up)
        if system || isFinished { computers = await RigSetup.macNames() }
        isCabled = await Bridge.state().isConnected
        stats = await HostStats.now(isReady: system)
        if system {
            idleMinutes = await RigSetup.idleMinutes()
            server = await RigSetup.serverState()
            isPaused = await RigSetup.isPaused()
        }
    }

    func setPaused(_ paused: Bool) async {
        guard !isPausing else { return }
        isPausing = true
        defer { isPausing = false }
        killProblem = nil
        do { try await RigSetup.setPaused(paused) } catch { killProblem = error.localizedDescription }
        isPaused = await RigSetup.isPaused()
    }

    func killDevices() async {
        guard !isKilling else { return }
        isKilling = true
        defer { isKilling = false }
        killProblem = nil
        do { try await Reset.killDevices() } catch { killProblem = error.localizedDescription }
        stats = await HostStats.now(isReady: true)
    }

    func setIdle(_ minutes: Int) {
        idleMinutes = minutes
        // Not saved, the next look shows the old time again.
        Task { try? await RigSetup.setIdleMinutes(minutes) }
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
        case .ended(.paired(let mac)): page = .paired(mac)
        case .ended(.expired): page = .closed(title: "Pairing closed", why: "It stays open for 2 minutes. Nothing was saved on either Mac.")
        case .ended(.tooManyTries): page = .closed(title: "Too many tries", why: "Pairing closed after 3 of them. Nothing was saved on either Mac.")
        case .ended(.failed(let why)): page = .closed(title: "Not paired", why: why)
        // The page that stopped it says where to go.
        case .ended(.stopped): break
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
        if let mac = await stopPairing() { page = .paired(mac) } else { page = rest }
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
            guard ok else { return }
            (isFinished, servesNetwork) = (true, false)
            UserDefaults.standard.set(true, forKey: Self.finished)
            await look()
            page = .home
        }
    }

    func pause() { steering?.cancel() }
    var isGoing: Bool { steps.contains { $0.state == .going } }
}

struct RigSetupPages: View {
    let model: RigFirstRun
    let back: () -> Void
    @Environment(\.dismissWindow) private var dismissWindow

    var body: some View {
        Group {
            switch model.page {
            case nil: ProgressView()
            case .needs?: RigNeeds(model: model, back: back)
            case .open(let until)?:
                SetupPage(title: "Now your Mac", words: "Open the app on the Mac you work on and pick “The one I work on”.") {
                    VStack(spacing: 18) {
                        SetupSign(symbol: "laptopcomputer", colour: .blue)
                        TimeLeft(until: until)
                    }
                } buttons: {
                    cancel
                    Spacer()
                    ProgressView().controlSize(.small)
                    Text("Waiting for your Mac").foregroundStyle(.secondary)
                }
            case .code(let mac, let left, let wasWrong, let until)?:
                RigCode(model: model, mac: mac, triesLeft: left, wasWrong: wasWrong, until: until) { cancel }
            case .closed(let title, let why)?:
                MessagePage(title: title, words: why, symbol: "clock", colour: .orange) {
                    Button("Back") { model.page = model.rest }
                    Spacer()
                    Button("Open pairing again") { Task { await model.openPairing() } }
                }
            case .paired(let mac)?:
                MessagePage(title: "Paired with \(model.title(of: mac))", words: "Now confirm on your Mac. Setup starts after that.", symbol: "checkmark", colour: .green) {
                    Button("Pair again") { Task { await model.openPairing() } }.help("If your Mac stopped before you confirmed")
                    Spacer()
                    Text("Waiting for \(model.title(of: mac))").foregroundStyle(.secondary)
                }
                .task {
                    while !Task.isCancelled {
                        if RigSetup.isConfirmed() { return model.start() }
                        try? await Task.sleep(for: .seconds(1))
                    }
                }
            case .working?: working
            case .home?: RigHome(model: model)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .task { await model.watch() }
    }

    private var cancel: some View {
        Button("Cancel") { Task { await model.cancelPairing() } }
    }

    private var working: some View {
        let hasFailed = model.steps.contains { $0.state == .failed }
        return SetupPage(
            title: hasFailed ? "One step did not work" : "Setting up",
            words: hasFailed ? "What is done stays done. Try again goes on from there." : "Nothing here needs you. You can walk away.", isCentred: false
        ) {
            SetupSteps(steps: model.steps).padding(.top, 18).frame(maxHeight: .infinity, alignment: .top)
        } buttons: {
            if model.isGoing { Button("Pause") { model.pause() } }
            if !model.isGoing { hide }
            Spacer()
            if model.isGoing { hide } else { Button(hasFailed ? "Try again" : "Go on") { model.start(mayAsk: true) } }
        }
    }

    private var hide: some View { Button("Hide") { dismissWindow(id: "setup") }.help("It goes on, and stays in the menu bar.") }
}

/// The only page on the rig that needs the person.
private struct RigNeeds: View {
    let model: RigFirstRun
    let back: () -> Void
    @State private var showsScript = false
    @State private var showsTerms = false
    @Environment(\.openURL) private var openURL

    var body: some View {
        let left = 3 - model.done.count
        SetupPage(
            title: "Three things, then you can walk away", words: "Everything that needs you is on this page. The rest runs by itself.", isCentred: false
        ) {
            VStack(alignment: .leading, spacing: 0) {
                need(
                    .password, "lock", "Your Mac password",
                    "Asked once, by macOS. It adds a separate user for devices and builds, sets the Thunderbolt address and keeps this Mac awake."
                        + (model.servesNetwork ? " This rig also serves your local network: setup ends that, so a Mac on Wi-Fi loses it." : ""),
                    "done"
                ) {
                    Button("What it does") { showsScript = true }
                    if model.isAsking { ProgressView().controlSize(.small) } else { Button("Allow…") { Task { await model.prepareSystem() } } }
                }
                need(.terms, "doc.text", "Android licences", "Google asks you to accept its terms for the Android tools.", "accepted") {
                    Button("Read…") { showsTerms = true }
                }
                need(.login, "arrow.left.arrow.right", "Remote Login", "Lets your Mac finish pairing and send source for builds.", "on") {
                    Button("Turn on…") { openURL(URL(string: "x-apple.systempreferences:com.apple.Sharing-Settings.extension")!) }
                }
                Divider()
                VStack(alignment: .leading, spacing: 8) {
                    if let problem = model.problem {
                        Label(problem, systemImage: "exclamationmark.triangle").lineLimit(2)
                    } else {
                        XcodeNote(xcode: model.xcode)
                    }
                    if model.isFileVaultOn { FileVaultNote() }
                }
                .padding(.top, 14)
            }
            .buttonBorderShape(.capsule)
            .padding(.top, 20)
            .frame(maxHeight: .infinity, alignment: .top)
        } buttons: {
            Button("Back", action: back)
            Spacer()
            if left > 0 { Text("\(left) left").foregroundStyle(.secondary) }
            Button("Next: pair") { Task { await model.openPairing() } }.disabled(left > 0 || model.isOpening)
        }
        .sheet(isPresented: $showsScript) { ReadSheet(title: "What runs with your password", text: model.setup.systemScript, isCode: true) }
        .sheet(isPresented: $showsTerms) { TermsSheet(model: model) }
    }

    private func need(
        _ need: RigFirstRun.Need, _ symbol: String, _ title: String, _ words: String, _ doneWord: String, @ViewBuilder buttons: () -> some View
    ) -> some View {
        VStack(spacing: 0) {
            Divider()
            HStack(spacing: 14) {
                Image(systemName: symbol).font(.title3).foregroundStyle(.blue).exactColour().frame(width: 26).accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).fontWeight(.semibold)
                    Text(words).font(.subheadline).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 16)
                if model.done.contains(need) {
                    Verdict(word: doneWord, symbol: "checkmark", colour: .green).font(.subheadline)
                } else {
                    buttons()
                }
            }
            .padding(.vertical, 13)
        }
    }
}

private struct RigCode<Cancel: View>: View {
    @Bindable var model: RigFirstRun
    let mac: String
    let triesLeft: Int
    let wasWrong: Bool
    let until: Date
    @ViewBuilder let cancel: Cancel
    @FocusState private var isFocused: Bool
    /// Until the person changes a digit, the boxes show the code that was wrong.
    @State private var refused: String?

    var body: some View {
        let isWrong = refused != nil && refused == model.typed
        SetupPage(
            title: isWrong ? "That's not the code" : "Type the code from your Mac",
            words: isWrong ? "Check the screen of your Mac and type it again." : "It is on the screen of \(model.title(of: mac))."
        ) {
            VStack(spacing: 18) {
                CodeBoxes(code: model.typed, isTyping: isFocused, isWrong: isWrong)
                    // The field that takes the keys lies under the boxes, so paste and VoiceOver work.
                    .background {
                        TextField("Code", text: $model.typed).textFieldStyle(.plain).opacity(0.01).focused($isFocused)
                            .onSubmit { Task { await model.typeCode() } }
                    }
                    .contentShape(.rect)
                    .onTapGesture { isFocused = true }
                if isWrong {
                    Verdict(word: "\(triesLeft) \(triesLeft == 1 ? "try" : "tries") left", symbol: "exclamationmark.triangle", colour: .red)
                } else {
                    TimeLeft(until: until, more: " · \(triesLeft) \(triesLeft == 1 ? "try" : "tries")")
                }
            }
        } buttons: {
            cancel
            Spacer()
            Button("Pair") { Task { await model.typeCode() } }.disabled(model.typed.count != 6 || isWrong)
        }
        .onAppear { isFocused = true }
        .onChange(of: triesLeft, initial: true) { if wasWrong { refused = model.typed } }
        .onChange(of: model.typed) { before, now in
            let digits = String(now.filter { $0.isASCII && $0.isNumber })
            // The first key after a wrong code starts a new one.
            let next = before == refused && digits.count == 7 ? String(digits.suffix(1)) : String(digits.prefix(6))
            if next != now { model.typed = next }
        }
    }
}

/// The rig once it runs, also what the menu bar shows on it.
struct RigHome: View {
    let model: RigFirstRun
    @State private var devices = RigDeviceList()
    @State private var showsDevices = false

    var body: some View {
        if showsDevices { RigDevicesPage(model: model, list: devices) { showsDevices = false } } else { home }
    }

    private var home: some View {
        SetupPage(title: model.title, words: "This Mac is the rig. It runs the devices and builds for your other Mac.", isCentred: false) {
            ScrollView {
                VStack(alignment: .leading, spacing: 8) {
                    RigFacts(model: model)
                    if model.done.contains(.password) { devicesLine }
                    if !model.isCabled {
                        Label("The Thunderbolt cable is not connected.", systemImage: "cable.connector").padding(.top, 8)
                    }
                    if model.isFileVaultOn { FileVaultNote().padding(.top, 8) }
                }
                .padding(.vertical, 18)
            }
        } buttons: {
            Button("Check every step again") { model.start(mayAsk: true) }.help("Also puts this app's copy of the rig server in place")
            Spacer()
            Picker("Stop idle devices after", selection: Binding(get: { model.idleMinutes }, set: { model.setIdle($0) })) {
                ForEach([15, 30, 60, 240], id: \.self) { minutes in
                    Text(Duration.seconds(minutes * 60).formatted(.units(allowed: [.hours, .minutes], width: .abbreviated))).tag(minutes)
                }
                Text("Never").tag(0)
            }
            .fixedSize()
            .help("A device nobody taps, types on or installs to is shut down, to free this Mac's memory")
            Spacer()
            ResetButton(isRig: true)
        }
        .task(id: model.done.contains(.password)) { if model.done.contains(.password) { await devices.look() } }
    }

    private var devicesLine: some View {
        VStack(spacing: 0) {
            Divider().padding(.top, 6)
            Button { showsDevices = true } label: {
                HStack(spacing: 6) {
                    Text("Devices").fontWeight(.semibold)
                    Spacer()
                    if let items = devices.items {
                        Text("\(items.count) · \(devices.bytes.formatted(.byteCount(style: .file))) on disk").foregroundStyle(.secondary).monospacedDigit()
                    }
                    Image(systemName: "chevron.right").imageScale(.small).foregroundStyle(.secondary).accessibilityHidden(true)
                }
                .frame(minHeight: 40)
                .contentShape(.rect)
            }
            .buttonStyle(.plain)
        }
    }
}

/// What iOS simulators still need, if anything. Android works without it.
private struct XcodeNote: View {
    let xcode: RigSetup.Xcode?
    @Environment(\.openURL) private var openURL

    var body: some View {
        switch xcode {
        case .missing?: line("Want iOS simulators too? Install Xcode any time.", "Get Xcode", "macappstore://apps.apple.com/app/id497799835")
        case .unopened?: line("For iOS simulators, open Xcode once and accept its licence.", "Open Xcode", "file:///Applications/Xcode.app")
        case .noSimulator?: line("For iOS simulators, add one in Xcode › Settings › Components.", "Open Xcode", "file:///Applications/Xcode.app")
        case .ready?: Text("Xcode is ready for iOS simulators.").foregroundStyle(.secondary)
        case nil: EmptyView()
        }
    }

    private func line(_ words: String, _ button: String, _ link: String) -> some View {
        HStack {
            Text(words).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            Spacer()
            Button(button) { openURL(URL(string: link)!) }.buttonBorderShape(.capsule)
        }
    }
}

private struct FileVaultNote: View {
    var body: some View {
        Label("FileVault is on: after a restart, unlock this Mac before your other Mac can use it.", systemImage: "lock.shield")
            .foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
    }
}

/// Whether the rig answers its Macs.
struct RigVerdict: View {
    let isUp: Bool
    var isPaused = false

    var body: some View {
        Group {
            if isUp, isPaused {
                Verdict(word: "paused", symbol: "pause.circle", colour: .yellow)
            } else if isUp {
                Verdict(word: "running", symbol: "checkmark", colour: .green)
            } else {
                Verdict(word: "not running", symbol: "exclamationmark.triangle", colour: .orange)
            }
        }
        .font(.subheadline)
    }
}

struct RigFacts: View {
    let model: RigFirstRun
    /// The panel says it in its heading.
    var hasServer = true
    @Environment(\.openWindow) private var openWindow
    /// Pair was pressed while a build runs, which pairing would stop.
    @State private var asksBeforePairing = false

    var body: some View {
        VStack(spacing: 0) {
            if hasServer {
                Divider()
                HStack(spacing: 12) {
                    Image(systemName: "macmini").font(.title3).frame(width: 24).accessibilityHidden(true)
                    Text("Rig server").fontWeight(.semibold)
                    Spacer()
                    RigVerdict(isUp: model.isServerUp, isPaused: model.isPaused)
                }
                .frame(minHeight: 44)
            }
            ForEach(model.macs, id: \.self) { mac in
                Divider()
                HStack(spacing: 12) {
                    MacRow(name: model.title(of: mac), isThis: false)
                    if model.isServerUp, let linked = model.server?.linked {
                        if linked.contains(mac) {
                            Verdict(word: "linked", symbol: "checkmark", colour: .green).font(.subheadline)
                        } else {
                            Text("not connected").font(.subheadline).foregroundStyle(.secondary)
                        }
                    }
                }
                .frame(minHeight: 44)
            }
            if model.macs.count < RigTrust.maxMacs {
                Divider()
                HStack(spacing: 12) {
                    Image(systemName: "laptopcomputer").symbolRenderingMode(.monochrome).font(.title3).foregroundStyle(.secondary).frame(width: 24).accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(model.macs.isEmpty ? "No Mac yet" : "Room for one more Mac").fontWeight(.semibold)
                        Text("Two Macs can share this rig").font(.subheadline).foregroundStyle(.secondary)
                    }
                    Spacer()
                    if !asksBeforePairing {
                        Button("Pair…") {
                            if model.isServerUp, model.server?.building == true { asksBeforePairing = true } else { pair() }
                        }
                        .buttonBorderShape(.capsule)
                    }
                }
                .frame(minHeight: 52)
                if asksBeforePairing { pairingWarning }
            }
            if model.isServerUp {
                Divider()
                pauseRow.padding(.vertical, 12)
            }
            // Here, so the panel and the window both say why Pause or Kill did not work.
            if let problem = model.killProblem {
                Label(problem, systemImage: "exclamationmark.triangle").font(.subheadline)
                    .frame(maxWidth: .infinity, alignment: .leading).fixedSize(horizontal: false, vertical: true)
                    .padding(.bottom, 12)
            }
            if let stats = model.stats { numbers(stats) }
        }
    }

    private func pair() {
        asksBeforePairing = false
        openWindow(id: "setup")
        NSApp.activate()
        Task { await model.openPairing() }
    }

    /// In place, not a dialog: the menu bar panel closes under one.
    private var pairingWarning: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline, spacing: 12) {
                Image(systemName: "exclamationmark.triangle").frame(width: 24).accessibilityHidden(true)
                Text("A build is running. Pairing restarts the rig server, which stops it.").fixedSize(horizontal: false, vertical: true)
            }
            .font(.subheadline)
            HStack {
                Spacer()
                Button("Cancel") { asksBeforePairing = false }
                Button("Pair anyway") { pair() }
            }
            .buttonBorderShape(.capsule)
        }
        .padding(.bottom, 12)
    }

    private var pauseRow: some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 1) {
                Text(model.isPaused ? "Paused" : "Pause the rig").fontWeight(.semibold)
                Text(model.isPaused ? "Your Macs can't boot, build or install until you resume." : "Shuts down its devices and stops builds.")
                    .font(.subheadline).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            Spacer()
            Button(model.isPausing ? (model.isPaused ? "Resuming…" : "Pausing…") : (model.isPaused ? "Resume" : "Pause")) {
                let paused = !model.isPaused
                Task { await model.setPaused(paused) }
            }
            .buttonBorderShape(.capsule)
            .disabled(model.isPausing)
        }
    }

    /// Memory, how busy it is and what is running, read on this Mac.
    private func numbers(_ stats: HostStats) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Divider()
            if let memory = stats.memory { MemoryBar(memory: memory, devices: stats.devices.compactMap(\.bytes).reduce(0, +)) }
            FactRow(name: "Processor", value: stats.load.formatted(.percent.precision(.fractionLength(0))))
            if stats.devices.isEmpty {
                FactRow(name: "Running", value: "no devices")
            } else {
                ForEach(stats.devices) { device in
                    FactRow(name: device.name, value: device.bytes.map { $0.formatted(.byteCount(style: .memory)) } ?? "booted")
                }
            }
        }
        .monospacedDigit()
        .padding(.top, 4)
    }
}

/// What the menu bar icon opens on the rig.
struct RigPanel: View {
    let model: RigFirstRun
    @Environment(\.openSettings) private var openSettings
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 12) {
                Image(systemName: "macmini").font(.title3).frame(width: 24).accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 1) {
                    Text(model.title).font(.headline)
                    Text(model.page == .working ? "Setting up · \(model.steps.place)" : "This Mac is the rig").font(.subheadline).foregroundStyle(.secondary)
                        .monospacedDigit()
                }
                Spacer()
                if model.page == .home { RigVerdict(isUp: model.isServerUp, isPaused: model.isPaused) }
                SettingsButton {
                    NSApp.activate()
                    openSettings()
                }
            }
            switch model.page {
            case .home?: RigFacts(model: model, hasServer: false)
            case .working?:
                DoneBar(done: model.steps.done)
                if model.steps.contains(where: { $0.state == .failed }) {
                    Verdict(word: "One step did not work", symbol: "xmark", colour: .red)
                }
            default: Text("Setup is not finished.").foregroundStyle(.secondary)
            }
            HStack {
                Button(model.page == .home ? "Open" : "Show steps") {
                    openWindow(id: "setup")
                    NSApp.activate()
                }
                Spacer()
                if model.page == .home {
                    Button(model.isKilling ? "Killing…" : "Kill all devices", systemImage: "xmark.octagon", role: .destructive) {
                        Task { await model.killDevices() }
                    }
                    .labelStyle(.titleAndIcon)
                    .disabled(model.isKilling)
                    .help("Force quits every emulator, simulator and build on this Mac, at once. The rig server starts again by itself.")
                }
            }
            .buttonBorderShape(.capsule)
        }
        .padding(16)
        .frame(width: 344)
        .task { await model.watch() }
    }
}

private struct TermsSheet: View {
    let model: RigFirstRun
    @State private var terms: [AndroidTerms] = []
    @State private var problem: String?
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        ReadSheet(
            title: "Google's terms for the Android tools", text: problem ?? terms.map(\.text).joined(separator: "\n\n\n"),
            isLoading: terms.isEmpty && problem == nil
        ) {
            Button("Accept") {
                model.accept(terms)
                dismiss()
            }
            .disabled(terms.isEmpty)
        }
        .task { do { terms = try await AndroidTerms.fetch() } catch { problem = "Google's terms did not load. \(error.localizedDescription)" } }
    }
}

/// A long text to read before agreeing to something.
private struct ReadSheet<Agree: View>: View {
    let title: String
    let text: String
    var isCode = false
    var isLoading = false
    @ViewBuilder let agree: Agree
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(title).font(.headline)
            ScrollView {
                Text(text).font(isCode ? .system(size: 11, design: .monospaced) : .body).textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(12)
            }
            .overlay { if isLoading { ProgressView() } }
            .background(.quaternary.opacity(0.4), in: .rect(cornerRadius: 10))
            HStack {
                Spacer()
                Button("Close", role: .cancel) { dismiss() }
                agree
            }
            .buttonBorderShape(.capsule)
        }
        .padding(20)
        .frame(width: 580, height: 460)
    }
}

extension ReadSheet where Agree == EmptyView {
    init(title: String, text: String, isCode: Bool) { self.init(title: title, text: text, isCode: isCode) { EmptyView() } }
}
