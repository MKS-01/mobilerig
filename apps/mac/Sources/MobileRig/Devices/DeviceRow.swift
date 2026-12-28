import MobileRigStream
import SwiftUI

/// One device with what can be done to it now.
struct DeviceRow: View {
    let rig: RigModel
    let device: RigDevice
    @State private var isTargeted = false
    @Environment(Panel.self) private var panel
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        Group { if device.state == .off { off } else { on } }
        .lineLimit(1)
        .background(.primary.opacity(isTargeted ? 0.1 : 0), in: .rect(cornerRadius: 10))
        .contentShape(.rect)
        .dropDestination(for: URL.self) { files, _ in
            guard device.state == .running else { return false }
            Task {
                let outcome = await rig.install(files, on: device.avd)
                rig.say(outcome.ok ? "\(outcome.text) on \(device.name)" : outcome.text, about: device.avd, isGood: outcome.ok)
            }
            return true
        } isTargeted: { isTargeted = $0 && device.state == .running }
        .contextMenu { choices }
        .accessibilityElement(children: .contain)
    }

    @ViewBuilder private var choices: some View {
        if device.state == .off, !device.isPhone { Button("Boot", systemImage: "power") { boot() } }
        if device.state == .off, device.kind == .simulator {
            Button("Boot with all of iOS", systemImage: "square.stack.3d.up") { boot(whole: true) }
        }
        // With no Dock icon, this is how a window under others is found.
        if rig.shown.contains(device.avd) { Button("Bring to Front", systemImage: "macwindow", action: show) }
        if canStop { Button("Stop \(device.name)", systemImage: "stop.fill", action: stop) }
        if isConnectedPhone { Button("Disconnect \(device.name)", systemImage: "wifi.slash", action: disconnect) }
        if !device.isPhone {
            Divider()
            Button("Delete \(device.name)…", systemImage: "trash", role: .destructive) { Task { await rig.askToDelete(device) } }
                .disabled(rig.isPaused || device.state == .booting || device.state == .stopping)
        }
    }

    private var off: some View {
        HStack(spacing: 12) {
            icon
            RowWords(
                title: device.name, detail: Text(device.detail ?? [device.system, expected].compactMap(\.self).joined(separator: " · ")),
                help: expected == nil ? "" : "What it took when it last ran, or about what to expect")
                // What to do about a phone must not be cut off.
                .lineLimit(device.detail == nil ? 1 : 2)
            Spacer(minLength: 8)
            if rig.busy.contains(device.avd) {
                ProgressView().controlSize(.small)
            } else if device.kind == .wifi {
                RowButton(symbol: "xmark", label: "Remove \(device.name) from the list") { rig.phones.forget(device.avd) }
                RowButton(symbol: "wifi", label: "Connect \(device.name)") { Task { await rig.connect(device.avd) } }
            } else if !device.isPhone, device.detail == nil {
                HStack(spacing: 6) {
                    MoreMenu(name: device.name) { choices }
                    RowButton(symbol: "power", label: "Boot \(device.name)") { boot() }
                }
            }
        }
        .frame(minHeight: 40)
    }

    private var expected: String? {
        rig.expectedMemory(of: device.avd).map { "~\(Int($0).memoryGB) GB" }
    }

    private var on: some View {
        VStack(spacing: 6) {
            HStack(spacing: 12) {
                icon
                RowWords(title: device.name, detail: status)
                Spacer(minLength: 8)
                actions
            }
            if device.state == .booting { WaitingBar() }
            if let install = rig.installs[device.avd] { InstallProgress(install: install).font(.subheadline) }
        }
        .frame(minHeight: 44)
    }

    private var icon: some View {
        let isOff = device.state == .off
        return RowIcon(symbol: device.symbol, colour: isOff ? .secondary : device.platform.colour, font: isOff ? .callout : .body)
    }

    private var status: Text {
        switch device.state {
        case .booting:
            let words = "\(device.platform.word) is booting"
            return rig.startingSince[device.avd].map { Text("\(words) · \(Text($0, style: .timer))") } ?? Text(words)
        case .stopping: return Text("Stopping")
        case .running, .off:
            let memory = rig.memory(of: device.avd).map { Int64($0).formatted(.byteCount(style: .memory)) }
            // Only a panel that stays open is still there when a file is dragged from another app.
            // Among devices, "iPhone, iOS 27" reads as a simulator.
            let own = device.isOnThisMac ? device.isTablet ? "Your tablet" : "Your phone" : nil
            return Text([own, device.system, memory, panel.isPinned ? "drop an app here" : nil].compactMap(\.self).filter { !$0.isEmpty }.joined(separator: " · "))
        }
    }

    @ViewBuilder private var actions: some View {
        if rig.busy.contains(device.avd) || device.state == .stopping {
            ProgressView().controlSize(.small)
        } else if device.state == .booting {
            if canStop { stopButton }
        } else {
            HStack(spacing: 6) {
                WindowButton(rig: rig, avd: device.avd, name: device.name)
                if canStop { stopButton }
                if isConnectedPhone {
                    RowButton(
                        symbol: "wifi.slash", label: "Disconnect \(device.name)", help: "Stop using it. It stays paired.",
                        action: disconnect)
                }
            }
        }
    }

    private var stopButton: some View {
        RowButton(symbol: "stop.fill", label: "Stop \(device.name)", help: "Shut \(device.name) down", action: stop)
    }

    private var canStop: Bool { !device.isPhone && (device.state == .running || device.state == .booting) }

    private func boot(whole: Bool = false) {
        show()
        Task { await rig.start(device.avd, whole: whole) }
    }

    private func stop() { Task { await rig.stop(device.avd) } }

    private var isConnectedPhone: Bool { device.kind == .wifi && device.state == .running }

    private func disconnect() { Task { await rig.disconnect(device.avd) } }

    private func show() { openWindow.inFront("device", rig.windowID(device.avd)) }
}

extension RigDevice.Platform {
    var word: String { self == .ios ? "iOS" : "Android" }
    var symbol: String { self == .ios ? "iphone" : "smartphone" }
    var colour: Color { self == .ios ? .blue : .green }
}

extension RigDevice {
    var symbol: String {
        if postures != nil || name.contains("Duo") { return "rectangle.split.2x1" }
        return isTablet ? "ipad" : platform.symbol
    }
}

/// Shows or hides the window of something that runs, which goes on either way.
struct WindowButton: View {
    let rig: RigModel
    let avd: String
    let name: String
    @Environment(\.openWindow) private var openWindow
    @Environment(\.dismissWindow) private var dismissWindow

    var body: some View {
        if rig.shown.contains(avd) {
            RowButton(symbol: "eye.slash", label: "Hide \(name)", help: "Hide its window. \(name) keeps running.") {
                dismissWindow(id: "device", value: rig.windowID(avd))
            }
        } else {
            RowButton(symbol: "eye", label: "Show \(name)") { openWindow.inFront("device", rig.windowID(avd)) }
        }
    }
}

/// What is done seldom, behind three dots that look like a `RowButton`.
struct MoreMenu<Choices: View>: View {
    let name: String
    @ViewBuilder let choices: Choices

    var body: some View {
        Menu { choices } label: { RowSymbol(symbol: "ellipsis") }
            .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden).fixedSize()
            .help("More").accessibilityLabel("More for \(name)")
    }
}

/// A row's action: its symbol on a soft grey square, named to the pointer and to VoiceOver.
struct RowButton: View {
    let symbol: String
    let label: String
    var help: String?
    let action: () -> Void

    var body: some View {
        Button(action: action) { RowSymbol(symbol: symbol) }
            .buttonStyle(.plain)
            .help(help ?? label)
            .accessibilityLabel(label)
    }
}

struct RowSymbol: View {
    let symbol: String
    @State private var isPointedAt = false

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 8)
        Image(systemName: symbol)
            .font(.system(size: 12, weight: .semibold))
            .frame(width: 28, height: 28)
            .background(.primary.opacity(isPointedAt ? 0.2 : 0.1), in: shape)
            .contentShape(shape)
            .onHover { isPointedAt = $0 }
    }
}

/// An app on its way to a device.
struct InstallProgress: View {
    let install: RigModel.Install

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text("\(install.words) \(install.app)").lineLimit(1).truncationMode(.middle)
                Spacer(minLength: 8)
                if let sent = install.sent {
                    Text(sent, format: .percent.precision(.fractionLength(0))).foregroundStyle(.secondary).monospacedDigit()
                }
            }
            if let sent = install.sent { DoneBar(done: sent) } else { WaitingBar() }
        }
        .accessibilityElement(children: .combine)
    }
}

/// What the rig said to the last start or stop, with its question when it has one.
struct MessageCard: View {
    let rig: RigModel
    let message: RigModel.Message

    var body: some View {
        PanelCard(
            text: message.text, symbol: message.isGood ? "checkmark" : "exclamationmark.triangle",
            colour: message.isGood ? .green : message.asks ? .orange : .red
        ) {
            if message.asks {
                Button("Boot anyway") { Task { await rig.start(message.avd, whole: message.isWhole, confirmed: true) } }
                Button("Cancel") { rig.dismissMessage() }
            } else {
                Button("OK") { rig.dismissMessage() }
            }
        }
    }
}

/// How something went: only the symbol has a colour, so the words stay readable and nothing glares.
struct Verdict: View {
    let word: String
    let symbol: String
    let colour: Color

    var body: some View {
        Label {
            Text(word).foregroundStyle(.secondary)
        } icon: {
            Image(systemName: symbol).symbolRenderingMode(.monochrome).foregroundStyle(colour).exactColour()
        }
        .labelStyle(.titleAndIcon)
    }
}

/// Why the rig will take nothing now.
struct PausedNote: View {
    let rig: RigModel

    var body: some View {
        Verdict(word: "\(rig.title) is paused. Resume it there.", symbol: "pause.circle", colour: .orange)
            .font(.subheadline).fixedSize(horizontal: false, vertical: true)
    }
}
