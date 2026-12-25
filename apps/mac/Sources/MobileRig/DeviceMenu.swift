import MobileRigStream
import SwiftUI
import UniformTypeIdentifiers

/// Never seen, as the app has no Dock icon: it is what makes the shortcuts work. They are Simulator's where it has one.
struct DeviceCommands: Commands {
    @FocusedValue(DeviceModel.self) private var model

    var body: some Commands {
        CommandMenu("Device") { DeviceMenu(model: model) }
    }
}

/// Everything a device can be told, as the bar's More menu too.
struct DeviceMenu: View {
    let model: DeviceModel?
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        Group {
            if model?.isIOS != true {
                Button("Back", systemImage: "chevron.backward") { model?.send(.key("GoBack")) }.keyboardShortcut("[")
            }
            if model?.isApp != true {
                Button("Home", systemImage: "circle") { model?.send(.key("GoHome")) }
                    .keyboardShortcut("h", modifiers: [.command, .shift])
                Button("Recent Apps", systemImage: "square") { model?.send(.key("AppSwitch")) }
            }
            Button("Rotate", systemImage: model?.rotateSymbol ?? "rotate.left") { model?.rotate() }
                .keyboardShortcut(model?.isOnItsSide == true ? .rightArrow : .leftArrow)
                .disabled(model?.isIPhone == true)
            if let model, !model.postures.isEmpty {
                Menu("Fold", systemImage: model.posture.symbol) { PosturePicker(model: model) }
            }
        }
        .disabled(model?.canDrive != true)
        Menu("Size", systemImage: "arrow.up.left.and.arrow.down.right") {
            Button("Bigger", systemImage: "plus.magnifyingglass") { model?.chrome?.resize(.bigger) }.keyboardShortcut("+")
            Button("Smaller", systemImage: "minus.magnifyingglass") { model?.chrome?.resize(.smaller) }.keyboardShortcut("-")
            Button("Fit Screen", systemImage: "arrow.up.and.down") { model?.chrome?.resize(.fitScreen) }.keyboardShortcut("0")
        }
        .disabled(model == nil)
        Button("Screenshot", systemImage: "camera") { Task { await model?.takeScreenshot() } }
            .keyboardShortcut("s")
            .disabled(model?.isLive != true)
        if model?.isApp != true {
            Button("Install App…", systemImage: "square.and.arrow.down") { if let model { pickApp(for: model) } }
                .keyboardShortcut("o")
                .disabled(model?.device?.state != .running || model?.install != nil)
        }
        Button("Logs", systemImage: "text.alignleft") { if let model { openWindow(id: model.logs.id, value: model.logs.value) } }
            .keyboardShortcut("l")
            .disabled(model == nil || model?.isIPhone == true)
        // Nothing follows it for an iPhone.
        if model?.isIPhone != true { Divider() }
        if let model, model.isOnThisMac, !model.isIPhone {
            Button("Disconnect \(model.name)", systemImage: "wifi.slash") { Task { await model.rig.disconnect(model.avd) } }
                .disabled(model.device?.state != .running)
        } else if model?.isIPhone != true {
            Button("Stop \(model?.name ?? "Device")", systemImage: "stop.fill") {
                if let model {
                    Task { if let app = model.app { await model.rig.droidsim?.stop(app.id) } else { await model.rig.stop(model.avd) } }
                }
            }
            .disabled(model?.device?.state != .running || model?.device?.isPhone == true)
        }
    }

    /// The same as dropping the file on the window.
    private func pickApp(for model: DeviceModel) {
        guard let device = model.device, let file = AppPicker.file(for: device) else { return }
        Task { await model.install([file]) }
    }
}

enum AppPicker {
    /// The project folder the person chose, or nil.
    static func projectFolder(_ message: String = "Choose a project's folder. It needs a git repository and a mobilerig.toml.") -> URL? {
        let panel = NSOpenPanel()
        (panel.canChooseDirectories, panel.canChooseFiles) = (true, false)
        panel.message = message
        panel.prompt = "Choose"
        return Panel.ask(panel.runModal) == .OK ? panel.url : nil
    }

    /// The .apk the person chose for droidsim, or nil.
    static func apk() -> URL? {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [UTType(filenameExtension: "apk")].compactMap(\.self)
        panel.message = "Choose an app you built or trust. A debug APK is in app/build/outputs/apk/debug."
        panel.prompt = "Run"
        return Panel.ask(panel.runModal) == .OK ? panel.url : nil
    }

    /// The app file the person chose for a device, or nil.
    static func file(for device: RigDevice) -> URL? {
        let panel = NSOpenPanel()
        let types = device.kind == .iphone ? ["app"] : device.platform == .ios ? ["app", "zip"] : ["apk"]
        panel.allowedContentTypes = types.compactMap { UTType(filenameExtension: $0) }
        panel.message = "Choose an app to install on \(device.name)"
        panel.prompt = "Install"
        return Panel.ask(panel.runModal) == .OK ? panel.url : nil
    }
}
