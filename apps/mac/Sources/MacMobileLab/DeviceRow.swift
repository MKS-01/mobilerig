import LabStream
import SwiftUI

/// One device with what can be done to it now: the same row in the panel and in All devices.
struct DeviceRow: View {
    let rig: RigModel
    let device: RigDevice
    @Environment(\.openWindow) private var openWindow
    @Environment(\.dismissWindow) private var dismissWindow

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: symbol)
                .font(.title3)
                .foregroundStyle(tint)
                .frame(width: 24)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 1) {
                Text(device.name).fontWeight(device.state == .off ? .regular : .semibold)
                status.font(.subheadline).foregroundStyle(.secondary)
            }
            .lineLimit(1)
            Spacer(minLength: 8)
            actions
        }
        .frame(minHeight: 40)
        .accessibilityElement(children: .contain)
    }

    @ViewBuilder private var status: some View {
        switch device.state {
        case .off: Text(device.detail ?? device.system)
        case .booting:
            if let since = rig.startingSince[device.avd] {
                Text("Starting · \(Text(since, style: .timer))").monospacedDigit()
            } else {
                Text("Starting")
            }
        case .stopping: Text("Stopping")
        case .running:
            let memory = rig.memory(of: device.avd).map { Int64($0).formatted(.byteCount(style: .memory)) }
            Text([device.system, memory].compactMap(\.self).filter { !$0.isEmpty }.joined(separator: " · "))
        }
    }

    @ViewBuilder private var actions: some View {
        if rig.busy.contains(device.avd) || device.state == .stopping {
            ProgressView().controlSize(.small)
        } else {
            HStack(spacing: 6) {
                switch device.state {
                case .off:
                    if !device.isPhone {
                        Button("Start", systemImage: "play.fill") {
                            show()
                            Task { await rig.start(device.avd) }
                        }
                        .accessibilityLabel("Start \(device.name)")
                    }
                case .running where !rig.shown.contains(device.avd):
                    Button("Show", systemImage: "macwindow", action: show).accessibilityLabel("Show \(device.name)")
                case .running:
                    Button("Hide", systemImage: "eye.slash") { dismissWindow(id: "device", value: device.avd) }
                        .help("Close its window. The device keeps running.")
                        .accessibilityLabel("Hide \(device.name)")
                case .booting, .stopping: EmptyView()
                }
                if device.state != .off, !device.isPhone {
                    Button("Stop", systemImage: "stop.fill") { Task { await rig.stop(device.avd) } }
                        .labelStyle(.iconOnly)
                        .help("Shut \(device.name) down")
                        .accessibilityLabel("Stop \(device.name)")
                }
            }
            .labelStyle(.titleAndIcon)
            .buttonBorderShape(.capsule)
        }
    }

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

/// What the rig said to the last start or stop, with its question when it has one.
struct MessageCard: View {
    let rig: RigModel
    let message: RigModel.Message

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Label(message.text, systemImage: message.asks ? "questionmark.circle" : "exclamationmark.triangle")
                .fixedSize(horizontal: false, vertical: true)
            HStack {
                if message.asks {
                    Button("Start anyway") { Task { await rig.start(message.avd, confirmed: true) } }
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
                        Rectangle().fill(.secondary).frame(width: 1, height: 11)
                    }
                    Capsule()
                        .fill(slot < capacity.running ? AnyShapeStyle(.tint) : AnyShapeStyle(.quaternary))
                        .frame(height: 5)
                }
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(capacity.running) running, room for \(left) more")
        .help("\(capacity.comfortable) leave room for a build beside them")
    }
}

/// Whether the rig is there.
struct RigState: View {
    let rig: RigModel

    var body: some View {
        switch rig.isAnswering {
        case _ where rig.problem != nil: Label("Not paired", systemImage: "exclamationmark.triangle")
        case true?: Label("Connected", systemImage: "checkmark").foregroundStyle(.teal)
        case false?: Label("Not answering", systemImage: "network.slash")
        case nil: Text("Connecting")
        }
    }
}
