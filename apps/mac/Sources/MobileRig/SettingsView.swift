import AppKit
import MobileRigSetup
import MobileRigStream
import SwiftUI

/// The same page on both Macs: the Macs drawn with their names, then what this one can do.
/// Names are for the screen; keys and logs keep the callsigns.
struct SettingsView: View {
    @Bindable var rig: RigModel
    @Bindable var thisRig: RigFirstRun
    let isRig: Bool
    @AppStorage("showsMenuBarIcon") private var showsMenuBarIcon = true
    @Environment(\.openWindow) private var openWindow
    @State private var isAskingToClear = false
    @State private var buildNote: String?
    @State private var activityNote: String?

    private var finished: [RigBuilds.Build] { rig.builds.filter { !$0.isGoing } }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            macs.padding(.bottom, 20)
            Divider()
            if isRig { rigRows } else if rig.hasRig { historyRows }
            if !isRig { agentRows }
            appRows
        }
        .padding(.horizontal, 28)
        .padding(.vertical, 22)
        .frame(width: 520)
        .fixedSize(horizontal: false, vertical: true)
        .task { if isRig { await thisRig.watch() } else if rig.hasRig { await rig.watchBuilds(every: .seconds(5)) } }
        .confirmationDialog("Clear every project's builds?", isPresented: $isAskingToClear) {
            Button("Clear", role: .destructive) { Task { buildNote = await rig.clearAllBuilds() ?? "Build history cleared." } }
        } message: {
            Text("The finished builds, their output and their .apk files are deleted from \(rig.title).")
        }
    }

    // MARK: The Macs

    /// The Macs you work on stand on the left, the spare one on the right, on both screens.
    private var macs: some View {
        HStack(alignment: .top, spacing: 10) {
            if isRig {
                ForEach(thisRig.macs, id: \.self) { mac in
                    MacPicture(symbol: "laptopcomputer", caption: "Connects here", name: Binding(
                        get: { thisRig.macNicknames[mac] ?? "" }, set: { thisRig.macNicknames[mac] = $0 }),
                        usual: thisRig.computers[mac] ?? mac)
                }
                if !thisRig.macs.isEmpty { Cable() }
                MacPicture(symbol: "macmini", caption: "This Mac", name: $thisRig.nickname, usual: Host.current().localizedName ?? RigFirstRun.name)
            } else {
                MacPicture(symbol: "laptopcomputer", caption: "This Mac", name: $rig.nickname, usual: Host.current().localizedName ?? "")
                if rig.hasRig {
                    Cable()
                    MacPicture(symbol: "macmini", caption: "Spare Mac", name: $rig.rigNickname, usual: rig.computer ?? rig.name)
                }
            }
        }
        .frame(maxWidth: .infinity)
        .help("Left empty, a Mac has its name from System Settings")
    }

    // MARK: Rows

    @ViewBuilder private var historyRows: some View {
        SettingHeading("On \(rig.title)")
        SettingRow(symbol: "shippingbox", colour: .green, title: "Build history", detail: buildNote ?? builds) {
            Button("Clear…") { isAskingToClear = true }.disabled(finished.isEmpty)
        }
        Divider()
        SettingRow(symbol: "clock", colour: .orange, title: "Activity list", detail: activityNote ?? "Hides old entries here. The record stays.") {
            Button("Clear") { Task { activityNote = await rig.clearActivity() ?? "Activity list cleared." } }
        }
    }

    private var builds: String {
        guard !finished.isEmpty else { return "No finished builds" }
        let bytes = finished.compactMap(\.artifact?.bytes).reduce(0, +)
        let count = "\(finished.count) \(finished.count == 1 ? "build" : "builds")"
        return bytes == 0 ? count : "\(count) · \(bytes.formatted(.byteCount(style: .file))) of app files"
    }

    @ViewBuilder private var rigRows: some View {
        SettingHeading("This rig")
        SettingRow(symbol: "moon.zzz", colour: .blue, title: "Stop idle devices after", detail: "Frees this Mac's memory") {
            Picker("Stop idle devices after", selection: Binding(get: { thisRig.idleMinutes }, set: { thisRig.setIdle($0) })) {
                ForEach([15, 30, 60, 240], id: \.self) { minutes in
                    Text(Duration.seconds(minutes * 60).formatted(.units(allowed: [.hours, .minutes], width: .abbreviated))).tag(minutes)
                }
                Text("Never").tag(0)
            }
            .labelsHidden()
            .fixedSize()
        }
        Divider()
        SettingRow(symbol: "checklist", colour: .green, title: "Setup", detail: "Also puts this app's rig server in place") {
            Button("Check again") {
                openWindow(id: "setup")
                thisRig.start(mayAsk: true)
            }
            // Before pairing there is nothing to check, and it would run every step.
            .disabled(!thisRig.isFinished)
        }
        Divider()
        SettingRow(symbol: "xmark.octagon", colour: .red, title: "Kill all devices", detail: thisRig.killProblem ?? "Force quits emulators, simulators and builds") {
            Button(thisRig.isKilling ? "Killing…" : "Kill", role: .destructive) { Task { await thisRig.killDevices() } }.disabled(thisRig.isKilling)
        }
    }

    @ViewBuilder private var agentRows: some View {
        @Bindable var agent = rig.agent
        SettingHeading("AI agents")
        SettingRow(
            symbol: "sparkles", colour: .secondary, title: "Let agents use your devices",
            detail: agent.problem ?? (agent.isOn ? "Any program you run can use this while it is on" : "Screenshots, taps, typing and installs")
        ) {
            Toggle("Let agents use your devices", isOn: $agent.isOn).toggleStyle(.switch).labelsHidden()
        }
        if agent.isOn {
            Divider()
            SettingRow(symbol: "terminal", colour: .secondary, title: "Set up Claude Code", detail: "Run the command once in Terminal") {
                Button("Copy Command") {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(AgentAccess.setupCommand, forType: .string)
                }
            }
        }
        if !agent.recent.isEmpty {
            ScrollView {
                VStack(spacing: 0) {
                    ForEach(agent.recent) { entry in
                        HStack(spacing: 12) {
                            Text(entry.when, format: .dateTime.hour().minute().second()).monospacedDigit().foregroundStyle(.secondary)
                            Text(entry.words).lineLimit(1)
                            Spacer()
                        }
                        .font(.subheadline)
                        .padding(.leading, 32)
                        .frame(minHeight: 22)
                    }
                }
            }
            .frame(height: min(CGFloat(agent.recent.count) * 22, 154))
        }
    }

    /// The rig answered with a server that is not the one this app carries.
    private var isRigBehind: Bool {
        guard !isRig, let mine = AppVersion.server, let theirs = rig.reach?.server else { return false }
        return theirs != mine
    }

    @ViewBuilder private var appRows: some View {
        SettingHeading("This app")
        SettingRow(symbol: "info.circle", colour: .secondary, title: "Version", detail: AppVersion.shown) { EmptyView() }
        if isRigBehind {
            Divider()
            SettingRow(
                symbol: "exclamationmark.triangle", colour: .orange, title: "\(rig.title) runs another server",
                detail: "Put the same build on both Macs, then press Check again in the spare Mac's Settings"
            ) { EmptyView() }
        }
        Divider()
        SettingRow(symbol: "menubar.rectangle", colour: .secondary, title: "Show in the menu bar") {
            Toggle("Show in the menu bar", isOn: $showsMenuBarIcon).toggleStyle(.switch).labelsHidden()
        }
        if !isRig {
            Divider()
            SettingRow(symbol: "gearshape", colour: .secondary, title: rig.hasRig ? "Set up this Mac again" : "Set up a spare Mac") {
                Button("Set up…") { openWindow(id: "setup") }
            }
        }
        Divider()
        SettingRow(symbol: "arrow.counterclockwise", colour: .secondary, title: "Start over", detail: isRig || rig.hasRig ? "Removes the pairing" : nil) {
            ResetButton(isRig: isRig)
        }
    }
}

private struct MacPicture: View {
    let symbol: String
    let caption: String
    @Binding var name: String
    let usual: String

    var body: some View {
        VStack(spacing: 8) {
            Image(systemName: symbol).font(.system(size: 44, weight: .thin)).foregroundStyle(.blue).symbolRenderingMode(.monochrome)
                .frame(height: 50).accessibilityHidden(true)
            TextField(caption, text: $name, prompt: Text(usual)).labelsHidden().textFieldStyle(.roundedBorder).multilineTextAlignment(.center)
                .accessibilityLabel("Name of \(usual)")
            Text(caption).font(.subheadline).foregroundStyle(.secondary)
        }
        .frame(maxWidth: 190)
    }
}

private struct Cable: View {
    var body: some View {
        Image(systemName: "ellipsis").font(.title2).foregroundStyle(.tertiary).frame(height: 50).accessibilityHidden(true)
    }
}

private struct SettingHeading: View {
    let text: String
    init(_ text: String) { self.text = text }

    var body: some View {
        Text(text).font(.subheadline.weight(.semibold)).foregroundStyle(.secondary).padding(.top, 16).padding(.bottom, 2)
            .accessibilityAddTraits(.isHeader)
    }
}

private struct SettingRow<Control: View>: View {
    let symbol: String
    let colour: Color
    let title: String
    var detail: String?
    @ViewBuilder let control: Control

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: symbol).symbolRenderingMode(.monochrome).foregroundStyle(colour).exactColour().frame(width: 20).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 1) {
                Text(title)
                if let detail { Text(detail).font(.subheadline).foregroundStyle(.secondary) }
            }
            Spacer()
            control.buttonBorderShape(.capsule)
        }
        .frame(minHeight: 44)
    }
}
