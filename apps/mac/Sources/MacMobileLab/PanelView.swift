import LabStream
import SwiftUI

/// What the menu bar icon opens: the rig's devices, its builds, and how it is doing.
struct PanelView: View {
    enum Tab: String, CaseIterable, Identifiable {
        case devices = "Devices", builds = "Builds", rig = "Rig"
        var id: Self { self }
    }

    let rig: RigModel
    @State var tab = Tab.devices
    @Environment(\.openWindow) private var openWindow

    /// In the All devices window, not one of its own.
    private func showSettings() {
        rig.askedForSettings = true
        openWindow(id: "all")
        NSApp.activate()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            if rig.agent.isOn {
                HStack(spacing: 8) {
                    Image(systemName: "sparkles").accessibilityHidden(true)
                    Text("Agents can control your devices").font(.subheadline)
                    Spacer()
                    Button("Turn Off") { rig.agent.isOn = false }.buttonBorderShape(.capsule)
                }
            }
            if rig.hasRig { withRig } else { alone }
        }
        .padding(16)
        .frame(width: 344)
        .onAppear { rig.agent.openWindow = { openWindow(id: "device", value: $0) } }
        .task { await rig.watch() }
    }

    /// A Mac used on its own: its phones, and the way to add a spare Mac later.
    @ViewBuilder private var alone: some View {
        HStack(spacing: 12) {
            Image(systemName: "laptopcomputer").font(.title3).frame(width: 24).accessibilityHidden(true)
            Text(rig.myTitle).font(.headline)
            Spacer()
            SettingsButton(open: showSettings)
        }
        if let message = rig.message { MessageCard(rig: rig, message: message) }
        PhoneList(rig: rig, isInPanel: true)
        Divider()
        HStack {
            Button {
                openWindow(id: "setup")
                NSApp.activate()
            } label: {
                HStack(spacing: 4) {
                    Text("Set up a spare Mac")
                    Image(systemName: "chevron.right").font(.caption.weight(.semibold))
                }
                .font(.subheadline).foregroundStyle(.secondary).frame(minHeight: 24).contentShape(.rect)
            }
            .buttonStyle(.plain)
            Spacer()
            AllDevicesLink(rig: rig)
        }
    }

    @ViewBuilder private var withRig: some View {
        header
        if let problem = rig.problem {
            Text(problem).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            if !rig.needsUpdate {
                Button("Set up…") {
                    openWindow(id: "setup")
                    NSApp.activate()
                }
                .buttonBorderShape(.capsule)
            }
        } else if rig.isAnswering == false {
            Text("Check that \(rig.title) is awake and connected. This keeps trying.").foregroundStyle(.secondary)
            AllDevicesLink(rig: rig)
        } else if rig.isAnswering == true {
            Picker("Show", selection: $tab) {
                ForEach(Tab.allCases) { Text($0.rawValue) }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .controlSize(.large)
            .buttonSizing(.flexible)
            switch tab {
            case .devices: DevicesTab(rig: rig)
            case .builds: BuildsTab(rig: rig)
            case .rig: RigTab(rig: rig)
            }
        }
        // Phones need no rig, so they are here also when it is away.
        if rig.isAnswering != true || rig.problem != nil || tab == .devices {
            Divider()
            // The Devices tab has it when the rig answers; without one a phone's news is said here.
            if rig.isAnswering != true || rig.problem != nil, let message = rig.message { MessageCard(rig: rig, message: message) }
            PhoneList(rig: rig, isInPanel: true)
        }
    }

    private var header: some View {
        HStack(spacing: 12) {
            Image(systemName: "macmini").font(.title3).frame(width: 24).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 1) {
                Text(rig.title).font(.headline)
                if rig.isAnswering == true, let link = rig.linkText {
                    Text(link).font(.subheadline).foregroundStyle(.secondary).monospacedDigit()
                }
            }
            Spacer()
            RigState(rig: rig).font(.subheadline)
            SettingsButton(open: showSettings)
        }
    }
}

struct SettingsButton: View {
    let open: () -> Void

    var body: some View { RowButton(symbol: "gearshape", label: "Settings", action: open) }
}

private struct AllDevicesLink: View {
    let rig: RigModel
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        Button {
            openWindow(id: "all")
            NSApp.activate()
        } label: {
            HStack(spacing: 4) {
                Text(rig.devices.isEmpty ? "Open the window" : "All \(rig.devices.count)")
                Image(systemName: "chevron.right").font(.caption.weight(.semibold))
            }
            .font(.subheadline)
            .foregroundStyle(.secondary)
            .frame(minHeight: 24)
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityLabel("All devices, in a window")
    }
}

private struct DevicesTab: View {
    let rig: RigModel

    var body: some View {
        if let message = rig.message { MessageCard(rig: rig, message: message) }
        if rig.isPaused { PausedNote(rig: rig) }
        if rig.isFirstRun, !rig.isPaused, let first = rig.off.first(where: { $0.platform == .android && !$0.isPhone }) {
            // A phone on the rig's USB is there without being booted.
            ForEach(rig.running) { DeviceRow(rig: rig, device: $0, isInPanel: true) }
            FirstDevice(rig: rig, device: first)
        } else {
            list
        }
    }

    @ViewBuilder private var list: some View {
        if rig.running.isEmpty {
            Text("Nothing is running").foregroundStyle(.secondary)
        } else {
            VStack(spacing: 6) { ForEach(rig.running) { DeviceRow(rig: rig, device: $0, isInPanel: true) } }
        }
        Divider()
        VStack(spacing: 2) {
            HStack {
                TabHeading(rig.recent.isEmpty ? "Off" : "Used lately")
                Spacer()
                AllDevicesLink(rig: rig)
            }
            ForEach(rig.off.prefix(3)) { DeviceRow(rig: rig, device: $0, isInPanel: true).disabled(rig.isPaused) }
        }
        if let capacity = rig.activity?.capacity {
            Divider()
            RoomMeter(capacity: capacity)
        }
    }
}

/// Straight after setup: one device to boot, and where a project comes in.
private struct FirstDevice: View {
    let rig: RigModel
    let device: RigDevice
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        VStack(spacing: 10) {
            Image(systemName: "smartphone").symbolRenderingMode(.monochrome).font(.system(size: 34)).foregroundStyle(.green).exactColour()
                .accessibilityHidden(true)
            Text("Boot your first device").font(.headline).accessibilityAddTraits(.isHeader)
            Text("\(device.name), \(device.system). It opens in its own window.")
                .font(.subheadline).foregroundStyle(.secondary).multilineTextAlignment(.center)
            Button("Boot \(device.name)") {
                openWindow(id: "device", value: device.avd)
                NSApp.activate()
                Task { await rig.start(device.avd) }
            }
            .buttonBorderShape(.capsule)
            .controlSize(.large)
        }
        .padding(14)
        .frame(maxWidth: .infinity)
        .background(.quaternary.opacity(0.5), in: .rect(cornerRadius: 14))
        .task { await rig.loadProjects() }
        // Not before the rig has said: the row would show, then go.
        if rig.hasProjectList, rig.projects.isEmpty {
            Divider()
            HStack(spacing: 12) {
                Image(systemName: "shippingbox").font(.title3).foregroundStyle(.secondary).frame(width: 24).accessibilityHidden(true)
                Text("Build on the rig")
                Spacer()
                Button("Add a project…") {
                    rig.askedToAddProject = true
                    openWindow(id: "all")
                    NSApp.activate()
                }
                .buttonBorderShape(.capsule)
            }
        }
        HStack {
            Spacer()
            AllDevicesLink(rig: rig)
        }
    }
}
