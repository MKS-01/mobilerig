import LabSetup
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

/// The first run: which Mac this is, then that Mac's own pages.
struct SetupWindow: View {
    let rig: RigModel
    let thisRig: RigFirstRun
    let thisMac: MacSetup
    @State var role: Role?
    @State private var cable = Bridge.State()
    @Environment(\.openWindow) private var openWindow
    @Environment(\.dismissWindow) private var dismissWindow

    var body: some View {
        Group {
            switch role {
            case nil: picker
            case .mac?: MacSetupPages(rig: rig, model: thisMac) { role = nil }
            case .rig?: RigSetupPages(model: thisRig) { role = nil }
            }
        }
        .frame(width: 660, height: 540)
    }

    private var picker: some View {
        SetupPage(title: "Which Mac is this?", words: "Open the app on both Macs and pick one on each.", hasIcon: true) {
            HStack(spacing: 14) {
                RoleCard(role: .mac, title: "The one I work on", words: "Devices show up here, live.") { role = .mac }
                RoleCard(role: .rig, title: "The spare one", words: "It becomes the rig: it runs the devices and builds.") { role = .rig }
            }
            .frame(height: 226)
        } buttons: {
            VStack(spacing: 12) {
                if cable.isConnected {
                    Verdict(word: "Another Mac is connected over Thunderbolt", symbol: "checkmark", colour: .green)
                } else {
                    Label("Connect the two Macs with a Thunderbolt 4 cable", systemImage: "cable.connector").foregroundStyle(.secondary)
                }
                HStack(spacing: 8) {
                    Text("No spare Mac?").foregroundStyle(.secondary)
                    Button("Use this Mac with your phone", action: useAlone).buttonBorderShape(.capsule)
                }
            }
            .frame(maxWidth: .infinity)
        }
        .task {
            while !Task.isCancelled {
                cable = await Bridge.state()
                try? await Task.sleep(for: .seconds(2))
            }
        }
    }

    /// An Android phone on Wi-Fi needs no rig. One can still be set up later, from Settings or the panel.
    private func useAlone() {
        UserDefaults.standard.removeObject(forKey: MacSetup.unfinished)
        Role.mac.save()
        openWindow(id: "all")
        openWindow(id: "phone")
        dismissWindow(id: "setup")
    }
}

private struct RoleCard: View {
    let role: Role
    let title: String
    let words: String
    let pick: () -> Void
    @State private var isPointedAt = false

    var body: some View {
        Button(action: pick) {
            VStack(alignment: .leading, spacing: 6) {
                TwoMacs(lit: role).frame(maxWidth: .infinity, maxHeight: .infinity)
                Text(title).font(.headline)
                Text(words).foregroundStyle(.secondary).multilineTextAlignment(.leading)
                    // Two lines in both, so the titles line up.
                    .lineLimit(2, reservesSpace: true)
            }
            .padding(20)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(.quaternary.opacity(isPointedAt ? 0.9 : 0.5), in: .rect(cornerRadius: 18))
            .contentShape(.rect(cornerRadius: 18))
        }
        .buttonStyle(.plain)
        .onHover { isPointedAt = $0 }
        .animation(.easeOut(duration: 0.12), value: isPointedAt)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isButton)
    }
}

/// A laptop, a cable, and a small Mac with devices on it. The one that is meant is blue.
private struct TwoMacs: View {
    let lit: Role

    var body: some View {
        HStack(alignment: .bottom, spacing: 8) {
            Image(systemName: "laptopcomputer").font(.system(size: 58, weight: .thin))
                .foregroundStyle(lit == .mac ? AnyShapeStyle(.blue) : AnyShapeStyle(.tertiary))
            Line().stroke(.tertiary, style: .init(lineWidth: 1.5, lineCap: .round, dash: [1, 5])).frame(width: 26, height: 2).padding(.bottom, 12)
            VStack(spacing: 5) {
                HStack(alignment: .bottom, spacing: 7) {
                    Image(systemName: "iphone").font(.system(size: 28, weight: .light))
                    Image(systemName: "smartphone").font(.system(size: 24, weight: .light))
                    Image(systemName: "ipad").font(.system(size: 34, weight: .light))
                }
                Image(systemName: "macmini").font(.system(size: 42, weight: .thin))
            }
            .foregroundStyle(lit == .rig ? AnyShapeStyle(.blue) : AnyShapeStyle(.tertiary))
        }
        .symbolRenderingMode(.monochrome)
        .accessibilityHidden(true)
    }

    private nonisolated struct Line: Shape {
        func path(in rect: CGRect) -> Path {
            Path { path in
                path.move(to: CGPoint(x: rect.minX, y: rect.midY))
                path.addLine(to: CGPoint(x: rect.maxX, y: rect.midY))
            }
        }
    }
}
