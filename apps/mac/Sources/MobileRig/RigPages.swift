import MobileRigSetup
import SwiftUI

/// The panel on the spare Mac: its first run, then how it is doing.
struct RigPages: View {
    let model: RigFirstRun
    let back: () -> Void

    var body: some View {
        Group {
            switch model.page {
            case nil: ProgressView().controlSize(.small).frame(width: 344, height: 120)
            case .working?: working
            case .home?: RigHome(model: model)
            default: pairing.holdsPanel()
            }
        }
        .task { await model.watch() }
    }

    @ViewBuilder private var pairing: some View {
        switch model.page {
        case .needs?: RigNeeds(model: model, back: Role.saved == .rig ? nil : back)
        case .open(let until)?:
            PanelPage(title: "Now your Mac", detail: "On the spare Mac") {
                PanelSign(
                    title: "Waiting for your Mac", line: "Open the app on the Mac you work on and pick “The one I work on”.",
                    symbol: "laptopcomputer", colour: .blue)
                TimeLeft(until: until).frame(maxWidth: .infinity)
            } foot: {
                cancel
                Spacer()
                ProgressView().controlSize(.small)
            }
        case .code(let mac, let left, let wasWrong, let until)?:
            RigCode(model: model, mac: mac, triesLeft: left, wasWrong: wasWrong, until: until) { cancel }
        case .closed(let title, let why)?:
            PanelPage(title: model.title, detail: "On the spare Mac") {
                PanelSign(title: title, line: why, symbol: "clock")
            } foot: {
                Button("Back") { model.page = model.rest }
                Spacer()
                Button("Open pairing again") { Task { await model.openPairing() } }
            }
        case .paired(let mac)?:
            PanelPage(title: model.title, detail: "On the spare Mac") {
                PanelSign(
                    title: "Paired with \(model.title(of: mac))", line: "Now confirm on your Mac. Setup starts after that.",
                    symbol: "checkmark", colour: .green)
            } foot: {
                Button("Pair again") { Task { await model.openPairing() } }.help("If your Mac stopped before you confirmed")
                Spacer()
                ProgressView().controlSize(.small)
            }
        case .working?, .home?, nil: EmptyView()
        }
    }

    private var cancel: some View {
        Button("Cancel") { Task { await model.cancelPairing() } }
    }

    private var working: some View {
        let hasFailed = model.steps.contains { $0.state == .failed }
        return PanelPage(
            title: hasFailed ? "One step did not work" : "Setting up", detail: hasFailed ? "What is done stays done" : "Nothing here needs you"
        ) {
            SetupSteps(steps: model.steps)
        } foot: {
            if model.isGoing {
                Button("Pause") { model.pause() }
            } else {
                Spacer()
                Button(hasFailed ? "Try again" : "Go on") { model.start(mayAsk: true) }
            }
        }
    }
}

/// The only page on the rig that needs the person.
private struct RigNeeds: View {
    enum Reading { case script, terms }

    let model: RigFirstRun
    let back: (() -> Void)?
    @State private var reading: Reading?
    @Environment(\.openURL) private var openURL

    var body: some View {
        switch reading {
        case .script?: ReadPage(title: "What runs with your password", text: model.setup.systemScript, isCode: true) { reading = nil }
        case .terms?: TermsPage(model: model) { reading = nil }
        case nil: needs
        }
    }

    private var needs: some View {
        let left = 3 - model.done.count
        return PanelPage(title: "Three things, then walk away", detail: "On the spare Mac", back: back) {
            need(
                .password, "lock", "Your Mac password",
                "Asked once, by macOS. It adds a user for devices and builds, sets the Thunderbolt address and keeps this Mac awake."
                    + (model.servesNetwork ? " This rig also serves your local network: setup ends that, so a Mac on Wi-Fi loses it." : ""),
                "done"
            ) {
                if model.isAsking { ProgressView().controlSize(.small) } else { Button("Allow…") { Task { await model.prepareSystem() } } }
            }
            Button("What it does") { reading = .script }.buttonBorderShape(.capsule).padding(.leading, 36)
            Divider()
            need(.terms, "doc.text", "Android licences", "Google’s terms for the Android tools", "accepted") {
                Button("Read…") { reading = .terms }
            }
            Divider()
            need(.login, "arrow.left.arrow.right", "Remote Login", "For pairing and source", "on") {
                Button("Turn on…") { openURL(URL(string: "x-apple.systempreferences:com.apple.Sharing-Settings.extension")!) }
            }
            Divider()
            if let problem = model.problem {
                PanelCard(text: problem) { Button("OK") { model.problem = nil } }
            } else {
                XcodeNote(xcode: model.xcode)
            }
            if model.isFileVaultOn { FileVaultNote() }
        } foot: {
            if left > 0 { Text("\(left) left").foregroundStyle(.secondary) }
            Spacer()
            Button("Next: pair") { Task { await model.openPairing() } }.disabled(left > 0 || model.isOpening)
        }
    }

    private func need(
        _ need: RigFirstRun.Need, _ symbol: String, _ title: String, _ words: String, _ doneWord: String, @ViewBuilder button: () -> some View
    ) -> some View {
        PanelRow(symbol: symbol, colour: .blue, title: title, detail: words) {
            if model.done.contains(need) {
                Verdict(word: doneWord, symbol: "checkmark", colour: .green).font(.subheadline)
            } else {
                button()
            }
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
        PanelPage(title: isWrong ? "That’s not the code" : "Type the code from your Mac", detail: "On the spare Mac") {
            VStack(spacing: 12) {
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
                Text(isWrong ? "Check the screen of your Mac and type it again." : "It is on the screen of \(model.title(of: mac)).")
                    .foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 10)
        } foot: {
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

/// The rig once it runs.
private struct RigHome: View {
    let model: RigFirstRun
    @State private var devices = RigDeviceList()
    @State private var showsDevices = false
    /// Pair was pressed while a build runs, which pairing would stop.
    @State private var asksBeforePairing = false

    var body: some View {
        if showsDevices { RigDevicesPage(model: model, list: devices) { showsDevices = false } } else { home }
    }

    private var home: some View {
        PanelPage(title: model.title, detail: "This Mac is the rig") {
            RigVerdict(isUp: model.isServerUp, isPaused: model.isPaused)
        } fixed: {
            if let problem = model.killProblem {
                PanelCard(text: problem) { Button("OK") { model.killProblem = nil } }
            }
            if asksBeforePairing {
                PanelCard(text: "A build is running. Pairing restarts the rig server, which stops it.") {
                    Button("Pair anyway") { pair() }
                    Button("Cancel") { asksBeforePairing = false }
                }
            }
        } content: {
            if !model.isCabled {
                PanelRow(
                    symbol: "cable.connector", colour: model.isWireless ? .secondary : .orange, title: "The Thunderbolt cable is not connected",
                    detail: model.isWireless ? "Your Macs use Wi-Fi until it is back" : nil) {}
                Divider()
            }
            macs
            if model.done.contains(.password) {
                PanelLink(
                    symbol: "smartphone", title: "Devices",
                    detail: devices.items.map { "\($0.count) · \(devices.bytes.formatted(.byteCount(style: .file))) on disk" }
                ) { showsDevices = true }
                Divider()
            }
            controls
            if model.isFileVaultOn { FileVaultNote().font(.subheadline) }
            if let stats = model.stats { numbers(stats) }
            HStack {
                Text(AppVersion.short).foregroundStyle(.secondary).help(AppVersion.shown)
                Spacer()
                Button("Quit") { NSApp.terminate(nil) }.buttonBorderShape(.capsule)
            }
        } foot: {
            Button(model.isKilling ? "Killing…" : "Kill all devices", role: .destructive) { Task { await model.killDevices() } }
                .disabled(model.isKilling)
                .help("Force quits every emulator, simulator and build on this Mac, at once. The rig server starts again by itself.")
            Spacer()
            ResetButton(isRig: true)
        }
        .task(id: model.done.contains(.password)) { if model.done.contains(.password) { await devices.look() } }
    }

    @ViewBuilder private var macs: some View {
        ForEach(model.macs, id: \.self) { mac in
            PanelRow(symbol: "laptopcomputer", title: model.title(of: mac)) {
                if model.isServerUp, let linked = model.server?.linked {
                    if linked.contains(mac) {
                        Verdict(word: "linked", symbol: "checkmark", colour: .green).font(.subheadline)
                    } else {
                        Text("not connected").font(.subheadline).foregroundStyle(.secondary)
                    }
                }
            }
            Divider()
        }
        if model.macs.count < RigTrust.maxMacs {
            PanelRow(
                symbol: "laptopcomputer", title: model.macs.isEmpty ? "No Mac yet" : "Room for one more Mac", detail: "Two Macs can share this rig"
            ) {
                if !asksBeforePairing {
                    Button("Pair…") { if model.isServerUp, model.server?.building == true { asksBeforePairing = true } else { pair() } }
                }
            }
            Divider()
        }
    }

    private func pair() {
        asksBeforePairing = false
        Task { await model.openPairing() }
    }

    @ViewBuilder private var controls: some View {
        PanelRow(symbol: "moon.zzz", title: "Stop idle devices after") {
            Picker("Stop idle devices after", selection: Binding(get: { model.idleMinutes }, set: { model.setIdle($0) })) {
                ForEach([15, 30, 60, 240], id: \.self) { minutes in
                    Text(Duration.seconds(minutes * 60).formatted(.units(allowed: [.hours, .minutes], width: .abbreviated))).tag(minutes)
                }
                Text("Never").tag(0)
            }
            .labelsHidden()
            .fixedSize()
        }
        Divider()
        if model.isServerUp {
            PanelRow(
                symbol: "wifi", title: "Wireless",
                detail: model.isWireless ? "Paired Macs reach this one over Wi-Fi when the cable is out" : "Off: only the cable reaches this Mac"
            ) {
                Toggle("Wireless", isOn: Binding(get: { model.isWireless }, set: { on in Task { await model.setWireless(on) } }))
                    .toggleStyle(.switch).labelsHidden()
            }
            Divider()
            PanelRow(
                symbol: "pause.circle", title: model.isPaused ? "Paused" : "Pause the rig",
                detail: model.isPaused ? "Your Macs can’t boot, build or install until you resume" : "Ends devices and builds"
            ) {
                Button(model.isPausing ? (model.isPaused ? "Resuming…" : "Pausing…") : (model.isPaused ? "Resume" : "Pause")) {
                    let paused = !model.isPaused
                    Task { await model.setPaused(paused) }
                }
                .disabled(model.isPausing)
            }
            Divider()
        }
        PanelRow(symbol: "checkmark", title: "Setup", detail: model.isServerUp ? "After an app update" : "Puts the rig server back") {
            Button("Check again") { model.start(mayAsk: true) }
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

private struct TermsPage: View {
    let model: RigFirstRun
    let back: () -> Void
    @State private var terms: [AndroidTerms] = []
    @State private var problem: String?
    @State private var attempt = 0

    var body: some View {
        if let problem {
            PanelPage(title: "Google’s terms", back: back) {
                PanelSign(title: "They did not load", line: problem, symbol: "exclamationmark.triangle")
            } foot: {
                Button("Try again") {
                    self.problem = nil
                    attempt += 1
                }
            }
        } else {
            reading
        }
    }

    private var reading: some View {
        ReadPage(
            title: "Google’s terms for the Android tools", text: terms.map(\.text).joined(separator: "\n\n\n"),
            isLoading: terms.isEmpty, back: back
        ) {
            Button("Accept") {
                model.accept(terms)
                back()
            }
            .disabled(terms.isEmpty)
        }
        .task(id: attempt) { do { terms = try await AndroidTerms.fetch() } catch { if !Task.isCancelled { problem = error.localizedDescription } } }
    }
}

/// A long text to read before agreeing to something.
private struct ReadPage<Agree: View>: View {
    let title: String
    let text: String
    var isCode = false
    var isLoading = false
    let back: () -> Void
    @ViewBuilder let agree: Agree

    var body: some View {
        PanelPage(title: title, back: back) {
            if isLoading { ProgressView().controlSize(.small).frame(maxWidth: .infinity, minHeight: 200) }
            Text(text).font(isCode ? .system(size: 11, design: .monospaced) : .body).textSelection(.enabled)
        } foot: {
            Spacer()
            agree
        }
    }
}

extension ReadPage where Agree == EmptyView {
    init(title: String, text: String, isCode: Bool, back: @escaping () -> Void) {
        self.init(title: title, text: text, isCode: isCode, back: back) { EmptyView() }
    }
}
