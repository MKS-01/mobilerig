import LabStream
import SwiftUI

/// The bar over a device hides, so its buttons are also here. Shortcuts are Simulator's where it has one.
struct DeviceCommands: Commands {
    @FocusedValue(DeviceModel.self) private var model

    var body: some Commands {
        CommandMenu("Device") { DeviceMenu(model: model) }
    }
}

/// The Device menu's items, with the icons the bar uses.
struct DeviceMenu: View {
    let model: DeviceModel?

    var body: some View {
        Group {
            if model?.isIOS != true {
                Button("Back", systemImage: "chevron.backward") { model?.send(.key("GoBack")) }.keyboardShortcut("[")
            }
            Button("Home", systemImage: "circle") { model?.send(.key("GoHome")) }
                .keyboardShortcut("h", modifiers: [.command, .shift])
            Button("Recent Apps", systemImage: "square") { model?.send(.key("AppSwitch")) }
            Button("Rotate", systemImage: model?.rotateSymbol ?? "rotate.left") { model?.rotate() }
                .keyboardShortcut(model?.isLandscape == true ? .rightArrow : .leftArrow)
            if let model, !model.postures.isEmpty {
                Menu("Fold", systemImage: model.posture.symbol) { PosturePicker(model: model) }
            }
        }
        .disabled(model?.canDrive != true)
        Button("Screenshot", systemImage: "camera") { Task { await model?.takeScreenshot() } }
            .keyboardShortcut("s")
            .disabled(model?.isLive != true)
        Divider()
        Button("Stop \(model?.name ?? "Device")", systemImage: "stop.fill") {
            if let model { Task { await model.rig.stop(model.avd) } }
        }
        .disabled(model?.device?.state != .running || model?.device?.isPhone == true)
    }
}
