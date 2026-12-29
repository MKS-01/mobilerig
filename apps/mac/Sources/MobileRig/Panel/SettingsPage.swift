import AppKit
import MobileRigStream
import ServiceManagement
import SwiftUI

/// Settings of the Mac you work on. The spare Mac's are in its own panel (`RigSettings`).
struct SettingsPage: View {
    @Bindable var rig: RigModel
    @State private var opensAtLogin = SMAppService.mainApp.status == .enabled
    @State private var leave: Notices.Leave?
    @Environment(Panel.self) private var panel

    var body: some View {
        @Bindable var agent = rig.agent
        PanelPage(title: "Settings", back: { panel.page = .home }) {
            PanelRow(
                symbol: "sparkles", title: "Let agents use your devices",
                detail: agent.problem ?? (agent.isOn ? "Any program you run can use this while it is on" : "Screenshots, clips, taps, typing and installs")
            ) {
                Toggle("Let agents use your devices", isOn: $agent.isOn).toggleStyle(.switch).labelsHidden()
            }
            if agent.isOn {
                PanelRow(symbol: "terminal", title: "Set up Claude Code", detail: "Run the command once in Terminal") {
                    Button("Copy Command") { NSPasteboard.copy(AgentAccess.setupCommand) }
                }
            }
            if agent.recent.isEmpty {
                Hint("When on, each agent action is listed here.")
            } else {
                actions
            }
            Divider()
            PanelRow(symbol: "power", title: "Open at login") { Toggle("Open at login", isOn: $opensAtLogin).toggleStyle(.switch).labelsHidden() }
            notifications
            Divider()
            if isRigBehind {
                PanelRow(
                    symbol: "exclamationmark.triangle", colour: .orange, title: "\(rig.title) runs another server",
                    detail: "Put the same build on both Macs, then press Check again in Settings on the spare one"
                ) {}
                Divider()
            }
            PanelRow(
                symbol: "macmini", title: rig.hasRig ? "Set up again" : "Set up a spare Mac",
                detail: rig.hasRig ? "Pairs with a spare Mac" : "Runs devices and builds for this one"
            ) {
                Button("Set up…") { (panel.picked, panel.page) = (nil, .setup) }
            }
            Divider()
            PanelRow(symbol: "arrow.counterclockwise", title: "Start over", detail: rig.hasRig ? "Removes the pairing" : "Forgets this app’s settings") {
                ResetButton(isRig: false)
            }
        } foot: {
            Text(AppVersion.short).foregroundStyle(.secondary).help(AppVersion.shown)
            Spacer()
            Button("Quit") { NSApp.terminate(nil) }
        }
        // Asked again while the page shows: it is changed in System Settings.
        .task {
            while !Task.isCancelled {
                leave = await Notices.leave()
                try? await Task.sleep(for: .seconds(2))
            }
        }
        .onChange(of: opensAtLogin) { _, opens in
            guard opens != (SMAppService.mainApp.status == .enabled) else { return }
            do { try opens ? SMAppService.mainApp.register() : SMAppService.mainApp.unregister() } catch { opensAtLogin.toggle() }
        }
    }

    @ViewBuilder private var notifications: some View {
        let isShort = leave == .off || leave == .quiet
        let words =
            switch leave {
            case .off: "Off: you won’t hear that a build is done"
            case .quiet: "No banners: only in Notification Center"
            case .on: "When a build or a new device is done"
            case .unasked, nil: "For a finished build or a new device"
            }
        PanelRow(
            symbol: isShort ? "bell.slash" : "bell", colour: isShort ? .orange : .blue, title: "Notifications", detail: words
        ) {
            if leave == .unasked {
                Button("Allow…") { Notices.askLeave() }
            } else if leave != nil {
                Button("Open Settings…") { Notices.openSettings() }
            }
        }
    }

    private var actions: some View {
        ScrollView {
            VStack(spacing: 0) {
                ForEach(rig.agent.recent) { entry in
                    HStack(spacing: 10) {
                        Text(entry.when, format: .dateTime.hour().minute().second()).monospacedDigit().foregroundStyle(.secondary)
                        Text(entry.words).lineLimit(1)
                        Spacer(minLength: 0)
                    }
                    .font(.subheadline)
                    .frame(minHeight: 22)
                }
            }
        }
        .frame(height: min(CGFloat(rig.agent.recent.count) * 22, 154))
    }

    /// The rig answered with a server that is not the one this app carries.
    private var isRigBehind: Bool {
        guard let mine = AppVersion.server, let theirs = rig.reach?.server else { return false }
        return theirs != mine
    }
}
