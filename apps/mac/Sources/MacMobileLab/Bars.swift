import SwiftUI

/// Every bar in the app: the same height, round ends, no outline.
enum Bar { static let height: CGFloat = 6 }

/// Parts of a whole, each a pill of its own. An empty part takes no room, not even its gap.
struct PartsBar: View {
    struct Part: Identifiable {
        let id: String
        let amount: Double
        let fill: AnyShapeStyle
    }

    let parts: [Part]
    private let gap: CGFloat = 2

    var body: some View {
        let shown = parts.filter { $0.amount > 0 }
        let whole = shown.reduce(0) { $0 + $1.amount }
        GeometryReader { space in
            let room = space.size.width - gap * CGFloat(max(shown.count - 1, 0))
            HStack(spacing: gap) {
                ForEach(shown) { part in
                    // The last part takes what is left, so the bar always ends at the edge.
                    Capsule().fill(part.fill)
                        .frame(width: part.id == shown.last?.id ? nil : max(Bar.height, room * part.amount / whole))
                }
            }
        }
        .frame(height: Bar.height)
    }
}

/// Work whose end nobody knows: a pill that goes back and forth and never leaves the track.
struct WaitingBar: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        TimelineView(.animation(minimumInterval: 1 / 60, paused: reduceMotion)) { time in
            let turn = time.date.timeIntervalSinceReferenceDate.remainder(dividingBy: 2.4) / 2.4
            let place = reduceMotion ? 0 : 0.5 - 0.5 * cos(turn * 2 * .pi)
            GeometryReader { space in
                let pill = space.size.width * 0.3
                Capsule().fill(.quaternary)
                Capsule().fill(.tint).frame(width: pill).offset(x: (space.size.width - pill) * place)
            }
        }
        .frame(height: Bar.height)
        .accessibilityHidden(true)
    }
}
