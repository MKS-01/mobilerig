import MobileRigPhone
import MobileRigSetup
import MobileRigStream
import SwiftUI

@main
struct MobileRigApp: App {
    @NSApplicationDelegateAdaptor private var delegate: AppDelegate
    @State private var rig = RigModel()
    @State private var thisRig = RigFirstRun()
    @State private var thisMac = MacSetup()
    /// Read once: which windows open at launch can't change later.
    private let role = Role.saved
    @AppStorage("role") private var savedRole: String?
    @AppStorage(RigFirstRun.openedPairing) private var openedPairing = false
    /// macOS can hide menu bar icons too, so nothing is only there.
    @AppStorage("showsMenuBarIcon") private var showsMenuBarIcon = true

    var body: some Scene {
        Window("All devices", id: "all") { AllDevicesView(rig: rig, thisRig: thisRig) }
            // Square to start with; macOS keeps the size the person gives it.
            .defaultSize(width: 860, height: 860)
            .commands {
                DeviceCommands()
                // ⌘, goes to the page in this window; only the spare Mac has a Settings window.
                CommandGroup(replacing: .appSettings) { SettingsCommand(rig: rig, isRig: savedRole == Role.rig.rawValue) }
            }
            .defaultLaunchBehavior(role == .mac ? .presented : .suppressed)
            // Before the first run is over, a window from last time would open over it.
            .restorationBehavior(role == .mac ? .automatic : .disabled)

        Window("Set up", id: "setup") { SetupWindow(rig: rig, thisRig: thisRig, thisMac: thisMac, role: role == .rig ? .rig : thisMac.page == .finishing || thisMac.turnedAway != nil ? .mac : nil) }
            .windowStyle(.hiddenTitleBar)
            .windowResizability(.contentSize)
            .windowBackgroundDragBehavior(.enabled)
            .defaultLaunchBehavior(role == .mac ? .suppressed : .presented)
            .restorationBehavior(.disabled)

        Window("Pair a phone", id: "phone") { PairPhoneView(rig: rig) }
            .windowResizability(.contentSize)
            .defaultLaunchBehavior(.suppressed)
            .restorationBehavior(.disabled)

        WindowGroup("Device", id: "device", for: String.self) { $avd in
            if let avd { DeviceWindow(avd: avd, rig: rig) }
        }
        .defaultSize(width: 400, height: 860)
        .windowResizability(.contentMinSize)
        // A window from last time would ask for a device that may be off by now.
        .restorationBehavior(.disabled)

        WindowGroup("Logs", id: "logs", for: String.self) { $avd in
            if let avd { LogWindow(avd: avd, rig: rig) }
        }
        .defaultSize(width: 860, height: 520)
        .restorationBehavior(.disabled)

        MenuBarExtra(isInserted: $showsMenuBarIcon) {
            if savedRole == Role.rig.rawValue {
                RigPanel(model: thisRig)
            } else if thisMac.page == .finishing || thisMac.turnedAway != nil {
                SettingUpPanel(model: thisMac)
            } else {
                PanelView(rig: rig)
            }
        } label: {
            Image(nsImage: Self.menuBarIcon)
            if thisMac.page == .finishing {
                Text(thisMac.steps.short)
            } else if !rig.running.isEmpty {
                Text("\(rig.running.count)")
            }
        }
        .menuBarExtraStyle(.window)

        Settings {
            SettingsView(rig: rig, thisRig: thisRig, isRig: savedRole == Role.rig.rawValue || savedRole == nil && openedPairing)
        }
    }

    private static let menuBarIcon: NSImage = {
        let icon = Bundle.main.image(forResource: "MenuBarIcon")
            ?? NSImage(systemSymbolName: "macbook.and.iphone", accessibilityDescription: nil)!
        icon.isTemplate = true
        icon.accessibilityDescription = "MobileRig"
        return icon
    }()
}

private struct SettingsCommand: View {
    let rig: RigModel
    let isRig: Bool
    @Environment(\.openWindow) private var openWindow
    @Environment(\.openSettings) private var openSettings

    var body: some View {
        Button("Settings…") {
            guard !isRig else { return openSettings() }
            rig.askedForSettings = true
            openWindow(id: "all")
            NSApp.activate()
        }
        .keyboardShortcut(",")
    }
}

private final class AppDelegate: NSObject, NSApplicationDelegate {
    /// It lives on in the menu bar.
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }

    /// A phone's `adb` processes would stay behind, so quitting ends them first, for 2 seconds at most.
    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        guard PhoneCleanup.isNeeded else { return .terminateNow }
        var replied = false
        let reply = {
            guard !replied else { return }
            replied = true
            sender.reply(toApplicationShouldTerminate: true)
        }
        Task {
            await PhoneCleanup.runAll()
            reply()
        }
        Task {
            try? await Task.sleep(for: .seconds(2))
            reply()
        }
        return .terminateLater
    }
}
