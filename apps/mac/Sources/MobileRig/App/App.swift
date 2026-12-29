import MobileRigPhone
import MobileRigSetup
import SwiftUI

/// The panel is the app; only devices, their logs and a build's output have windows.
@main
struct MobileRigApp: App {
    @NSApplicationDelegateAdaptor private var delegate: AppDelegate

    var body: some Scene {
        WindowGroup("Device", id: "device", for: String.self) { $avd in
            if let avd { DeviceWindow(avd: delegate.device(avd), rig: delegate.model(of: avd)) }
        }
        .defaultSize(width: 400, height: 860)
        .windowResizability(.contentMinSize)
        .defaultLaunchBehavior(.suppressed)
        // A window from last time would ask for a device that may be off by now.
        .restorationBehavior(.disabled)
        .commands {
            // With no Dock icon the menus are never seen, but their shortcuts work.
            DeviceCommands()
            CommandGroup(replacing: .newItem) {}
            CommandGroup(replacing: .appSettings) {
                Button("Settings…") { if Role.saved == .mac { delegate.panel.show(.settings) } }.keyboardShortcut(",")
            }
        }

        WindowGroup("Logs", id: "logs", for: String.self) { $avd in
            if let avd { LogWindow(avd: delegate.device(avd), rig: delegate.model(of: avd)) }
        }
        .defaultSize(width: 860, height: 520)
        .defaultLaunchBehavior(.suppressed)
        .restorationBehavior(.disabled)

        WindowGroup("App logs", id: "quick-logs", for: String.self) { $id in
            if let id { QuickLogWindow(id: id, quick: delegate.quick) }
        }
        .defaultSize(width: 860, height: 520)
        .defaultLaunchBehavior(.suppressed)
        .restorationBehavior(.disabled)

        WindowGroup("Build output", id: "output", for: Int.self) { $id in
            if let id { OutputWindow(id: id, rig: delegate.rig) }
        }
        .defaultSize(width: 860, height: 520)
        .defaultLaunchBehavior(.suppressed)
        .restorationBehavior(.disabled)
    }
}

private final class AppDelegate: NSObject, NSApplicationDelegate {
    let rig = RigModel()
    /// This Mac's own simulators and emulators.
    private(set) lazy var here = RigModel(besides: rig)
    let panel = Panel()
    private lazy var notices = Notices(panel: panel) { [weak self] isHere in isHere ? self!.here : self!.rig }
    private let thisMac = MacSetup()
    private let storage = StorageModel()
    private(set) lazy var quick = QuickRunModel(here: here)
    private lazy var ports = SharedPorts(spare: rig, here: here)

    func model(of window: String) -> RigModel { window.hasPrefix(RigModel.hereMark) ? here : rig }
    func device(_ window: String) -> String { window.hasPrefix(RigModel.hereMark) ? String(window.dropFirst(RigModel.hereMark.count)) : window }

    func applicationWillFinishLaunching(_ notification: Notification) { _ = notices }

    func applicationDidFinishLaunching(_ notification: Notification) {
        if Role.saved != .rig { rig.agent.start(with: rig, and: here) }
        if Role.saved == .mac {
            thisMac.resume(for: rig)
            storage.start()
            ports.start()
            // Before an agent or the panel asks for the devices.
            Task { await quick.look() }
        }
        panel.install(PanelView(rig: rig, here: here, thisRig: RigFirstRun(), thisMac: thisMac).environment(storage).environment(quick).environment(ports))
        // Only a view can open a window, so an agent that comes before the panel was ever open opens it first.
        rig.agent.openWindow = { [rig, panel] id in
            rig.agent.openWindow = nil
            panel.show()
            Task {
                try? await Task.sleep(for: .milliseconds(300))
                rig.agent.openWindow?(id)
            }
        }
        // At login it only takes its place in the menu bar.
        let event = NSAppleEventManager.shared().currentAppleEvent
        let isLogin = event?.paramDescriptor(forKeyword: keyAEPropData)?.enumCodeValue == keyAELaunchedAsLogInItem
        if !isLogin || Role.saved == nil { panel.showOncePlaced() }
    }

    /// Opened again from Finder: macOS can hide the icon, so this shows the panel without it.
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows: Bool) -> Bool {
        panel.show()
        return false
    }

    /// It lives on in the menu bar.
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }

    /// A phone's `adb` processes and apps in droidsim would stay behind, and a clip would not play, so quitting ends them first, for 2 seconds at most.
    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        guard PhoneCleanup.isNeeded || !quick.runs.isEmpty || rig.agent.isRecording else { return .terminateNow }
        var replied = false
        let reply = {
            guard !replied else { return }
            replied = true
            sender.reply(toApplicationShouldTerminate: true)
        }
        Task {
            async let apps: Void = quick.endAll()
            async let clips: Void = rig.agent.endClips()
            await PhoneCleanup.runAll()
            await apps
            await clips
            reply()
        }
        Task {
            try? await Task.sleep(for: .seconds(2))
            reply()
        }
        return .terminateLater
    }
}
