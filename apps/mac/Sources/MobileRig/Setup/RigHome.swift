import AppKit
import MobileRigSetup
import SwiftUI

/// The rig once it runs: how it is doing. What is set once is behind the gear.
struct RigHome: View {
    enum Page { case home, devices, settings, activity }

    let model: RigFirstRun
    @State private var devices = RigDeviceList()
    @State private var page = Page.home
    @Environment(Panel.self) private var panel

    var body: some View {
        switch page {
        case .home: home
        case .devices: RigDevicesPage(model: model, list: devices) { page = .home }
        case .settings: RigSettings(model: model) { page = .home }
        case .activity: ActivityPage(title: model.title, load: model.load, uses: model.stats?.uses ?? []) { page = .home }
            .task { await model.watchLoad() }
        }
    }

    private var home: some View {
        PanelPage(title: model.title, state: verdict) {
            RowButton(symbol: "gearshape", label: "Settings") { page = .settings }
        } fixed: {
            RigProblem(model: model)
            trouble
        } content: {
            if let stats = model.stats {
                numbers(stats)
                Divider()
                running(stats)
            }
            if model.isReady {
                Divider()
                PanelLink(
                    symbol: "square.stack", title: "Devices",
                    detail: devices.items.map { "\($0.count) · \(devices.bytes.formatted(.byteCount(style: .file))) on disk" }
                ) { page = .devices }
            }
        } foot: {
            if isUp, !model.isPaused {
                Button(model.isPausing ? "Pausing…" : "Pause…") { Task { await pause() } }.disabled(model.isPausing || model.isKilling)
            }
            Spacer()
            // Also with nothing running: it ends what this page can't see, such as a server that hangs.
            Button(model.isKilling ? "Killing…" : "Kill all devices", role: .destructive) { Task { await model.killDevices() } }
                .disabled(model.isKilling)
                .help("Force quits every emulator, simulator and build on this Mac, at once. The rig server starts again by itself.")
        }
        .task(id: model.isReady) { if model.isReady { await devices.look() } }
        .task { await model.watchLoad() }
    }

    /// Whether the rig answers its Macs, and how many are there.
    private var verdict: Verdict {
        if model.isKilling { return Verdict(word: "restarting", symbol: "arrow.clockwise", colour: .secondary) }
        // Not trouble: with no Mac to let in, the server ends by itself.
        if model.macs.isEmpty { return Verdict(word: "no Mac paired", symbol: "laptopcomputer", colour: .secondary) }
        guard model.isServerUp else { return Verdict(word: "not running", symbol: "exclamationmark.triangle", colour: .orange) }
        if model.isPaused { return Verdict(word: "paused", symbol: "pause.circle", colour: .yellow) }
        let linked = model.server.map { server in model.macs.count { server.linked.contains($0) } }
        let macs = linked.map { $0 == 0 ? " · no Mac linked" : " · \($0) \($0 == 1 ? "Mac" : "Macs") linked" }
        return Verdict(word: "running\(macs ?? "")", symbol: "checkmark", colour: .green)
    }

    /// Killing ends the server too, which then comes back by itself.
    private var isUp: Bool { model.isServerUp || model.isKilling }
    private var isBuilding: Bool { model.isServerUp && model.server?.building == true }

    /// Only what the person has to do something about.
    @ViewBuilder private var trouble: some View {
        if model.macs.isEmpty {
            if model.isCabled {
                PanelCard(text: "No Mac is paired with this rig.", symbol: "laptopcomputer", colour: .secondary) { PairButton(model: model) }
            } else {
                PanelCard(text: "No Mac is paired with this rig. Connect the Thunderbolt cable to pair one.", symbol: "cable.connector") {}
            }
        } else if !isUp {
            if model.isCabled {
                PanelCard(text: "The rig server is not running, so no Mac can use this one.") { Button("Check again") { model.start(mayAsk: true) } }
            } else {
                PanelCard(text: "The rig server is not running. Connect the Thunderbolt cable to put it back.") {}
            }
        } else {
            if model.isPaused {
                PanelCard(text: "Your Macs can’t boot, build or install until you resume.", symbol: "pause.circle", colour: .yellow) {
                    Button(model.isPausing ? "Resuming…" : "Resume") { Task { await model.setPaused(false) } }.disabled(model.isPausing)
                }
            }
            if !model.isCabled, !model.isWireless {
                // No button to turn Wireless on: a Mac learns the way over Wi-Fi only while the cable is in.
                PanelCard(text: "No Mac can reach this one. Connect the Thunderbolt cable.", symbol: "cable.connector") {}
            }
        }
    }

    private func pause() async {
        let words = "Pause the rig?\nRunning devices and builds end. Your Macs can’t boot, build or install until you resume."
        if await panel.ask(words, do: "Pause") { await model.setPaused(true) }
    }

    /// Read on this Mac, which holds no key to ask its own server.
    @ViewBuilder private func numbers(_ stats: HostStats) -> some View {
        if let memory = stats.memory { MemoryBar(memory: memory, devices: stats.devices.compactMap(\.bytes).reduce(0, +)) }
        if model.isReady { LoadLine(load: model.load) { page = .activity } }
        if !model.isCabled, model.isWireless, !model.macs.isEmpty { FactRow(name: "Link", value: "Wi-Fi, the cable is out") }
    }

    private func running(_ stats: HostStats) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            TabHeading(stats.devices.isEmpty && !isBuilding ? "Nothing is running" : "Running now")
            ForEach(stats.devices) { device in
                PanelRow(symbol: device.platform.symbol, colour: device.platform.colour, title: device.name) {
                    Hint(device.bytes.map { $0.formatted(.byteCount(style: .memory)) } ?? "booted").monospacedDigit()
                }
            }
            if isBuilding { PanelRow(symbol: "shippingbox", title: "1 build") { Hint("running") } }
        }
    }
}

/// What is set once, and what is rarely needed.
private struct RigSettings: View {
    let model: RigFirstRun
    let back: () -> Void

    var body: some View {
        PanelPage(title: "Settings", back: back) {
        } fixed: {
            RigProblem(model: model)
        } content: {
            macs
            Divider()
            choices
            Divider()
            upkeep
            if model.isFileVaultOn { FileVaultNote() }
        } foot: {
            Text(AppVersion.short).foregroundStyle(.secondary).help(AppVersion.shown)
            Spacer()
            Button("Quit") { NSApp.terminate(nil) }
        }
    }

    private var macs: some View {
        VStack(alignment: .leading, spacing: 4) {
            TabHeading("Macs")
            ForEach(model.macs, id: \.self) { mac in
                PanelRow(symbol: "laptopcomputer", title: model.title(of: mac)) {
                    if model.isServerUp, let linked = model.server?.linked {
                        if linked.contains(mac) {
                            Verdict(word: "linked", symbol: "checkmark", colour: .green).font(.subheadline)
                        } else {
                            Hint("not linked")
                        }
                    }
                }
            }
            if model.macs.count < RigTrust.maxMacs {
                PanelRow(symbol: "plus", title: model.macs.isEmpty ? "No Mac yet" : "Room for one more") { PairButton(model: model) }
            }
        }
    }

    private var choices: some View {
        VStack(spacing: 4) {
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
            if model.isServerUp {
                PanelRow(symbol: "wifi", title: "Wireless", detail: model.isWireless ? "Used while the cable is out" : "Off: only the cable reaches this Mac") {
                    Toggle("Wireless", isOn: Binding(get: { model.isWireless }, set: { on in Task { await model.setWireless(on) } }))
                        .toggleStyle(.switch).labelsHidden()
                }
            }
        }
    }

    private var upkeep: some View {
        VStack(spacing: 4) {
            PanelRow(symbol: "checklist", title: "Setup", detail: setup) {
                // Its last step waits for the server to answer on the cable.
                Button("Check again") { model.start(mayAsk: true) }.disabled(model.macs.isEmpty || !model.isCabled)
            }
            PanelRow(symbol: "arrow.counterclockwise", title: "Start over", detail: "Removes every paired Mac") { ResetButton(isRig: true) }
        }
    }

    private var setup: String {
        if model.macs.isEmpty { return "Pair a Mac first" }
        if !model.isCabled { return "Connect the cable first" }
        return model.isServerUp ? "After an app update" : "Puts the rig server back"
    }
}

/// Why the last thing pressed on the rig did not work.
private struct RigProblem: View {
    let model: RigFirstRun

    var body: some View {
        if let problem = model.killProblem { PanelCard(text: problem) { Button("OK") { model.killProblem = nil } } }
    }
}

/// Opens pairing, after asking if that would stop a build.
private struct PairButton: View {
    let model: RigFirstRun
    @Environment(Panel.self) private var panel

    var body: some View {
        Button("Pair…") { Task { await pair() } }.disabled(model.isOpening)
    }

    private func pair() async {
        if model.isServerUp, model.server?.building == true {
            guard await panel.ask("A build is running\nPairing restarts the rig server, which stops it.", do: "Pair anyway") else { return }
        }
        await model.openPairing()
    }
}
