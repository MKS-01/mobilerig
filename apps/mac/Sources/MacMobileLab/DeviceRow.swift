import LabStream
import SwiftUI

/// One device with what can be done to it now, in the panel and in All devices.
struct DeviceRow: View {
    let rig: RigModel
    let device: RigDevice
    /// The panel has less room, so there an off device's button is only its word. The window has
    /// columns for what is off, and a picture for what runs.
    var isInPanel = false
    @State private var isPointedAt = false
    @Environment(\.openWindow) private var openWindow
    @Environment(\.dismissWindow) private var dismissWindow

    var body: some View {
        Group {
            if device.state == .off { off } else if isInPanel { on } else { tile }
        }
        .lineLimit(1)
        .contentShape(.rect)
        .onHover { isPointedAt = $0 }
        .contextMenu { if canStop { Button("Stop \(device.name)", systemImage: "stop.fill", action: stop) } }
        .accessibilityElement(children: .contain)
    }

    private var off: some View {
        HStack(spacing: 12) {
            icon
            Text(device.name)
            Spacer(minLength: 8)
            Text(device.detail ?? device.system).font(.subheadline).foregroundStyle(.secondary)
                .frame(width: isInPanel || device.detail != nil ? nil : 80, alignment: .leading)
            if !isInPanel, device.detail == nil {
                Text(rig.expectedMemory(of: device.avd).map { "~\(Int((Double($0) / 1_073_741_824).rounded())) GB" } ?? "")
                    .font(.subheadline).foregroundStyle(.secondary)
                    .frame(width: 60, alignment: .leading)
                    .help("What it is expected to take while it runs")
            }
            if rig.busy.contains(device.avd) {
                ProgressView().controlSize(.small)
            } else if !device.isPhone {
                Button("Boot") {
                    show()
                    Task { await rig.start(device.avd) }
                }
                .buttonStyle(BootStyle(isLink: isInPanel))
                .accessibilityLabel("Boot \(device.name)")
            }
        }
        .frame(minHeight: 32)
    }

    private var on: some View {
        VStack(spacing: 6) {
            HStack(spacing: 12) {
                icon
                VStack(alignment: .leading, spacing: 1) {
                    Text(device.name).fontWeight(.semibold)
                    status.font(.subheadline).foregroundStyle(.secondary)
                }
                Spacer(minLength: 8)
                actions.buttonBorderShape(.capsule)
            }
            if device.state == .booting { WaitingBar() }
        }
        .frame(minHeight: 44)
    }

    private var tile: some View {
        HStack(spacing: 14) {
            picture
            VStack(alignment: .leading, spacing: 3) {
                Text(device.name).font(.title3.weight(.semibold))
                status.font(.subheadline).foregroundStyle(.secondary)
                Group {
                    if let install = rig.installs[device.avd] {
                        InstallProgress(install: install).font(.subheadline)
                    } else {
                        if device.state == .booting { WaitingBar().padding(.vertical, 2) }
                        actions.buttonBorderShape(.capsule)
                    }
                }
                .padding(.top, 5)
            }
            Spacer(minLength: 0)
        }
        .frame(height: 104)
    }

    /// What is on its screen, when this Mac has its window open: nothing else sends one.
    @ViewBuilder private var picture: some View {
        if let picture = rig.pictures[device.avd] {
            let shape = RoundedRectangle(cornerRadius: 7), scale = min(104 / CGFloat(picture.height), 130 / CGFloat(picture.width))
            Image(decorative: picture, scale: 1)
                .resizable()
                .frame(width: CGFloat(picture.width) * scale, height: CGFloat(picture.height) * scale)
                .clipShape(shape)
                .overlay { shape.strokeBorder(.separator) }
        } else {
            RoundedRectangle(cornerRadius: 7).strokeBorder(.separator)
                .overlay { Image(systemName: symbol).font(.title).foregroundStyle(.secondary) }
                .frame(width: 78, height: 104)
                .accessibilityHidden(true)
        }
    }

    private var icon: some View {
        Image(systemName: symbol)
            .symbolRenderingMode(.monochrome)
            .font(device.state == .off ? .callout : .body)
            .foregroundStyle(tint)
            .exactColour()
            .frame(width: 24)
            .accessibilityHidden(true)
    }

    @ViewBuilder private var status: some View {
        switch device.state {
        case .booting:
            let words = isInPanel ? "\(device.platform == .ios ? "iOS" : "Android") is booting" : "Booting"
            if let since = rig.startingSince[device.avd] {
                Text("\(words) · \(Text(since, style: .timer))").monospacedDigit()
            } else {
                Text(words)
            }
        case .stopping: Text("Stopping")
        case .running, .off:
            let memory = rig.memory(of: device.avd).map { Int64($0).formatted(.byteCount(style: .memory)) }
            Text([isInPanel || memory == nil ? device.system : nil, memory].compactMap(\.self).filter { !$0.isEmpty }.joined(separator: " · "))
        }
    }

    @ViewBuilder private var actions: some View {
        if rig.busy.contains(device.avd) || device.state == .stopping {
            ProgressView().controlSize(.small)
        } else if device.state == .booting {
            if canStop { Button("Stop", action: stop).accessibilityLabel("Stop \(device.name)") }
        } else {
            HStack(spacing: 6) {
                // At the edge the row lines up on: the right in the panel, the left under a name.
                if !isInPanel { showOrHide }
                if canStop {
                    // Only while the pointer is on the row; it is in the row's menu and the Device menu too.
                    Button("Stop", action: stop)
                        .help("Shut \(device.name) down")
                        .accessibilityLabel("Stop \(device.name)")
                        .opacity(isPointedAt ? 1 : 0)
                }
                if isInPanel { showOrHide }
            }
        }
    }

    @ViewBuilder private var showOrHide: some View {
        if rig.shown.contains(device.avd) {
            Button("Hide") { dismissWindow(id: "device", value: device.avd) }
                .help("Close its window. The device keeps running.")
                .accessibilityLabel("Hide \(device.name)")
        } else {
            Button("Show", action: show).accessibilityLabel("Show \(device.name)")
        }
    }

    private var canStop: Bool { !device.isPhone && (device.state == .running || device.state == .booting) }

    private func stop() { Task { await rig.stop(device.avd) } }

    private func show() {
        openWindow(id: "device", value: device.avd)
        // From the menu bar another app is in front.
        NSApp.activate()
    }

    private var symbol: String {
        if device.postures != nil || device.name.contains("Duo") { return "rectangle.split.2x1" }
        if device.name.contains("iPad") || device.name.contains("Tablet") { return "ipad" }
        return device.platform == .ios ? "iphone" : "smartphone"
    }

    private var tint: Color {
        if device.state == .off { return .secondary }
        return device.platform == .ios ? .blue : .green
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

/// Blue words in the panel, a capsule in the window.
private struct BootStyle: PrimitiveButtonStyle {
    let isLink: Bool

    func makeBody(configuration: Configuration) -> some View {
        if isLink {
            Button(configuration).buttonStyle(.link).foregroundStyle(.blue)
        } else {
            Button(configuration).buttonStyle(.bordered).buttonBorderShape(.capsule)
        }
    }
}

/// What the rig said to the last start or stop, with its question when it has one.
struct MessageCard: View {
    let rig: RigModel
    let message: RigModel.Message

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Label(message.text, systemImage: message.asks ? "questionmark.circle" : message.isGood ? "checkmark" : "exclamationmark.triangle")
                .fixedSize(horizontal: false, vertical: true)
            HStack {
                if message.asks {
                    Button("Boot anyway") { Task { await rig.start(message.avd, confirmed: true) } }
                    Button("Cancel") { rig.dismissMessage() }
                } else {
                    Button("OK") { rig.dismissMessage() }
                }
            }
            .buttonBorderShape(.capsule)
        }
        .font(.callout)
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.quaternary, in: .rect(cornerRadius: 12))
    }
}

/// How many more devices the rig's memory holds.
struct RoomMeter: View {
    let capacity: RigActivity.Capacity

    private var left: Int { max(0, capacity.max - capacity.running) }

    var body: some View {
        VStack(spacing: 6) {
            HStack {
                Text(left == 0 ? "No room for more" : "Room for \(left) more")
                Spacer()
                Text("\(capacity.max) at most").foregroundStyle(.secondary)
            }
            .font(.subheadline)
            HStack(spacing: 4) {
                ForEach(0..<max(capacity.max, 1), id: \.self) { slot in
                    // Past the line, a build has to wait for memory.
                    if slot == capacity.comfortable, slot > 0 {
                        Rectangle().fill(.secondary).frame(width: 1, height: 12)
                    }
                    Capsule()
                        .fill(slot < capacity.running ? AnyShapeStyle(.blue) : AnyShapeStyle(.quaternary))
                        .frame(height: Bar.height)
                }
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(capacity.running) running, room for \(left) more")
        .help("\(capacity.comfortable) leave room for a build beside them")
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
            Image(systemName: symbol).foregroundStyle(colour).exactColour()
        }
        .labelStyle(.titleAndIcon)
    }
}

/// Whether the rig is there.
struct RigState: View {
    let rig: RigModel

    var body: some View {
        switch rig.isAnswering {
        case _ where rig.problem != nil: Label("Not paired", systemImage: "exclamationmark.triangle")
        case true?: Verdict(word: "linked", symbol: "checkmark", colour: .green)
        case false?: Label("Not answering", systemImage: "network.slash")
        case nil: Text("Connecting")
        }
    }
}
