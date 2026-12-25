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

/// The first page of the first run: which Mac this is.
struct RolePicker: View {
    /// Back to the devices, on a Mac that is only being set up again.
    let back: (() -> Void)?
    let pick: (Role) -> Void
    let useAlone: () -> Void
    @State private var cable = Bridge.State()

    var body: some View {
        PanelPage(title: "Which Mac is this?", detail: "With a spare Mac, open the app on both", symbol: "laptopcomputer", back: back) {
            RoleCard(symbol: "laptopcomputer", title: "The one I work on", words: "Devices show up here") { pick(.mac) }
            RoleCard(symbol: "macmini", title: "The spare one", words: "It runs devices and builds") { pick(.rig) }
            if back == nil { RoleCard(symbol: "laptopcomputer.and.iphone", title: "I only have this one", words: "Its own devices, and your phones", pick: useAlone) }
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
