import MobileRigSetup
import SwiftUI

typealias SetupStep = RigSetup.Step

extension Role {
    static let wasReset = "wasReset"

    static var saved: Role? {
        resolve(
            saved: UserDefaults.standard.string(forKey: "role"), unfinished: UserDefaults.standard.string(forKey: MacSetup.unfinished),
            isPinned: RigTrust().isPinned(RigModel.savedName), wasReset: UserDefaults.standard.bool(forKey: Role.wasReset))
    }

    func save() { UserDefaults.standard.set(rawValue, forKey: "role") }
}

/// The first page of the first run. One Mac is enough, so a second is only asked about by those who have one.
struct FirstPage: View {
    let useThisMac: () -> Void
    let addSpare: () -> Void

    var body: some View {
        PanelPage(title: "Set up MobileRig", detail: "You can change this later", symbol: "laptopcomputer") {
            RoleCard(symbol: "laptopcomputer", title: "Use this Mac", words: "Its own devices, and your phones", pick: useThisMac)
            RoleCard(symbol: "macmini", title: "I have a spare Mac too", words: "It runs devices and builds for this one", pick: addSpare)
        } foot: {}
        .holdsPanel()
    }
}

/// With a spare Mac: which of the two this is.
struct RolePicker: View {
    /// To the first page, or to the devices on a Mac that is in use already.
    let back: () -> Void
    let pick: (Role) -> Void
    @State private var cable = Bridge.State()

    var body: some View {
        PanelPage(title: "Set up a spare Mac", detail: "Open the app on both Macs", back: back) {
            RoleCard(symbol: "laptopcomputer", title: "This is the one I work on", words: "Devices show up here") { pick(.mac) }
            RoleCard(symbol: "macmini", title: "This is the spare one", words: "It runs devices and builds") { pick(.rig) }
            Divider()
            if cable.isConnected {
                Verdict(word: "Another Mac is on Thunderbolt", symbol: "checkmark", colour: .green).font(.subheadline)
            } else {
                Label("Connect the two Macs with a Thunderbolt 4 cable", systemImage: "cable.connector").font(.subheadline).foregroundStyle(.secondary)
            }
        } foot: {}
        .holdsPanel()
        .task {
            while !Task.isCancelled {
                cable = await Bridge.state()
                try? await Task.sleep(for: .seconds(2))
            }
        }
    }
}

private struct RoleCard: View {
    let symbol: String
    let title: String
    let words: String
    let pick: () -> Void
    @State private var isPointedAt = false

    var body: some View {
        PanelLink(symbol: symbol, colour: .blue, title: title, detail: words, open: pick)
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            .background(.quaternary.opacity(isPointedAt ? 0.9 : 0.5), in: .rect(cornerRadius: 12))
            .onHover { isPointedAt = $0 }
            .animation(.easeOut(duration: 0.12), value: isPointedAt)
    }
}
