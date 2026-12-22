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
            .defaultSize(width: 760, height: 620)
            .commands { DeviceCommands() }

        WindowGroup("Device", id: "device", for: String.self) { $avd in
            if let avd { DeviceWindow(avd: avd, rig: rig) }
        }
        .defaultSize(width: 400, height: 860)
        .windowResizability(.contentMinSize)
        // A window from last time would ask for a device that may be off by now.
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

/// The bar over a device hides, so its buttons are also here. Shortcuts are Simulator's where it has one.
private struct DeviceCommands: Commands {
    @FocusedValue(DeviceModel.self) private var model

    var body: some Commands {
        CommandMenu("Device") {
            Group {
                if model?.isIOS != true {
                    Button("Back") { model?.send(.key("GoBack")) }.keyboardShortcut("[")
                }
                Button("Home") { model?.send(.key("GoHome")) }.keyboardShortcut("h", modifiers: [.command, .shift])
                Button("Rotate") { model?.rotate() }
                    .keyboardShortcut(model?.isLandscape == true ? .rightArrow : .leftArrow)
            }
            .disabled(model?.canDrive != true)
            Divider()
            Button("Stop \(model?.name ?? "Device")") {
                if let model { Task { await model.rig.stop(model.avd) } }
            }
            .disabled(model?.device?.state != .running || model?.device?.isPhone == true)
        }
    }
}

private final class AppDelegate: NSObject, NSApplicationDelegate {
    /// It lives on in the menu bar.
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }
}
