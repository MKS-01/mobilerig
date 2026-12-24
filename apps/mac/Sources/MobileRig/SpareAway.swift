import MobileRigStream
import SwiftUI

extension RigModel {
    /// Paired, but nothing can be asked of it now: its own list is old, so this Mac's phones are shown.
    var isSpareAway: Bool { hasRig && (problem != nil || isAnswering == false) }
    /// The first answer is still on its way.
    var isReachingSpare: Bool { hasRig && problem == nil && isAnswering == nil }

    /// Why, for a banner or a whole page.
    var spareTrouble: (title: String, line: String, symbol: String) {
        if let problem {
            (needsUpdate ? "Update needed" : "Can’t connect to \(title)", problem, "exclamationmark.triangle")
        } else {
            ("\(title) isn’t answering", "Check that it is awake and connected. If it was reset, set it up again.", "moon.zzz")
        }
    }
}

/// One line on that at the top of a devices page; this Mac's phones stay below it.
struct SpareBanner: View {
    let rig: RigModel
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        let trouble = rig.spareTrouble
        return VStack(spacing: 14) {
            HStack(spacing: 12) {
                Image(systemName: trouble.symbol).font(.title2).symbolRenderingMode(.monochrome)
                    .foregroundStyle(.orange).exactColour().frame(width: 24).accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 2) {
                    Text(trouble.title).fontWeight(.semibold)
                    Text(trouble.line).font(.subheadline).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 12)
                if !rig.needsUpdate {
                    Button("Set up…") { openWindow(id: "setup") }.buttonBorderShape(.capsule).controlSize(.large)
                }
            }
            Divider()
        }
    }
}
