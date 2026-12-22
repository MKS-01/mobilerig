import LabStream
import SwiftUI

/// What the menu bar icon opens: the rig, what runs on it, and the devices used lately.
struct PanelView: View {
    let rig: RigModel
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Label(rig.name, systemImage: "macmini").font(.headline)
                Spacer()
                RigState(rig: rig).font(.subheadline)
            }
            if let message = rig.message { MessageCard(rig: rig, message: message) }
            if let problem = rig.problem {
                Text(problem).foregroundStyle(.secondary)
            } else if rig.isAnswering == false {
                Text("Check that \(rig.name) is awake and connected. This keeps trying.").foregroundStyle(.secondary)
            }
            if rig.isAnswering == true {
                if rig.running.isEmpty {
                    Text("Nothing is running").foregroundStyle(.secondary)
                } else {
                    VStack(spacing: 4) { ForEach(rig.running) { DeviceRow(rig: rig, device: $0) } }
                }
                Divider()
                HStack {
                    Text(rig.recent.isEmpty ? "Off" : "Used lately").font(.subheadline.weight(.semibold))
                        .foregroundStyle(.secondary)
                    Spacer()
                    allDevices
                }
                VStack(spacing: 0) { ForEach(rig.off.prefix(3)) { DeviceRow(rig: rig, device: $0) } }
                if let capacity = rig.activity?.capacity {
                    Divider()
                    RoomMeter(capacity: capacity)
                }
            } else {
                allDevices
            }
        }
        .padding(16)
        .frame(width: 344)
        .task { await rig.watch() }
    }

    private var allDevices: some View {
        Button(rig.devices.isEmpty ? "Open the window" : "All \(rig.devices.count)", systemImage: "macwindow.on.rectangle") {
            openWindow(id: "all")
            NSApp.activate()
        }
        .labelStyle(.titleAndIcon)
        .buttonStyle(.link)
    }
}
