import LabStream
import SwiftUI

@main
struct MacMobileLabApp: App {
    @NSApplicationDelegateAdaptor private var delegate: AppDelegate
    @State private var rig = RigModel()
    /// macOS can hide menu bar icons too, so nothing is only there.
    @AppStorage("showsMenuBarIcon") private var showsMenuBarIcon = true

    var body: some Scene {
        Window("All devices", id: "all") { AllDevicesView(rig: rig) }
            .defaultSize(width: 1160, height: 760)
            .commands { DeviceCommands() }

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
            PanelView(rig: rig)
        } label: {
            Image(nsImage: Self.menuBarIcon)
            if !rig.running.isEmpty { Text("\(rig.running.count)") }
        }
        .menuBarExtraStyle(.window)

        Settings {
            Form { Toggle("Show in the menu bar", isOn: $showsMenuBarIcon) }
                .padding(20)
                .frame(width: 320)
        }
    }

    private static let menuBarIcon: NSImage = {
        let icon = Bundle.main.image(forResource: "MenuBarIcon")
            ?? NSImage(systemSymbolName: "macbook.and.iphone", accessibilityDescription: nil)!
        icon.isTemplate = true
        icon.accessibilityDescription = "mac-mobile-lab"
        return icon
    }()
}

private final class AppDelegate: NSObject, NSApplicationDelegate {
    /// It lives on in the menu bar.
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }
}
