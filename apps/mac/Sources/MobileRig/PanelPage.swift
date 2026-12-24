import SwiftUI

/// Every page of the panel: a heading, what stays put, what may scroll, and what to press at the foot.
struct PanelPage<Actions: View, Fixed: View, Content: View, Foot: View>: View {
    let title: String
    var detail: String?
    /// Beside the heading of a page with no way back.
    var symbol = "macmini"
    /// Build output and long texts need more width.
    var isWide = false
    var back: (() -> Void)?
    @ViewBuilder var actions: Actions
    /// Tabs and cards: they stay in sight over a long list.
    @ViewBuilder var fixed: Fixed
    @ViewBuilder var content: Content
    @ViewBuilder var foot: Foot
    @Environment(Panel.self) private var panel

    var body: some View {
        PageColumn(room: panel.room - 32) {
            VStack(alignment: .leading, spacing: 12) {
                header
                if let question = panel.question { QuestionCard(question: question) }
                fixed
            }
            ScrollView {
                VStack(alignment: .leading, spacing: 12) { content }.frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.trailing, 16)
            }
            .scrollBounceBehavior(.basedOnSize)
            // Out to the panel's edge, so the scroll bar is beside the rows' buttons and not on them.
            .padding(.trailing, -16)
            // The gap is the foot's own, so a page without one ends where its content does.
            HStack(spacing: 8) { foot.padding(.top, 12) }.buttonStyle(.bordered).buttonBorderShape(.capsule).controlSize(.large)
        }
        .padding(16)
        .frame(width: isWide ? PanelPage<EmptyView, EmptyView, EmptyView, EmptyView>.wide : PanelPage<EmptyView, EmptyView, EmptyView, EmptyView>.width)
    }

    private var header: some View {
        HStack(spacing: 10) {
            if let back {
                RowButton(symbol: "chevron.left", label: "Back", action: back)
            } else {
                Image(systemName: symbol).symbolRenderingMode(.monochrome).font(.title3).frame(width: 24).accessibilityHidden(true)
            }
            VStack(alignment: .leading, spacing: 1) {
                Text(title).font(.headline).accessibilityAddTraits(.isHeader)
                if let detail { Text(detail).font(.subheadline).foregroundStyle(.secondary).monospacedDigit() }
            }
            .lineLimit(1)
            Spacer(minLength: 4)
            actions
            RowButton(
                symbol: panel.isPinned ? "pin.fill" : "pin", label: panel.isPinned ? "Let it close" : "Keep open",
                help: panel.isPinned ? "Close it when you click elsewhere" : "Keep it open when you click elsewhere"
            ) { panel.isPinned.toggle() }
        }
        .frame(minHeight: 32)
    }
}

extension PanelPage where Actions == EmptyView, Fixed == EmptyView, Content == EmptyView, Foot == EmptyView {
    static var width: CGFloat { 344 }
    static var wide: CGFloat { 560 }
}

extension PanelPage where Actions == EmptyView, Fixed == EmptyView {
    init(
        title: String, detail: String? = nil, symbol: String = "macmini", isWide: Bool = false, back: (() -> Void)? = nil,
        @ViewBuilder content: () -> Content, @ViewBuilder foot: () -> Foot
    ) {
        self.init(title: title, detail: detail, symbol: symbol, isWide: isWide, back: back, actions: {}, fixed: {}, content: content, foot: foot)
    }
}

/// Heading, list, foot. As tall as they are, up to the room there is; then the list scrolls and the others stay.
private nonisolated struct PageColumn: Layout {
    let room: CGFloat
    private static let gap: CGFloat = 12

    private func heights(_ subviews: Subviews, width: CGFloat?) -> [CGFloat] {
        var heights = subviews.map { $0.sizeThatFits(.init(width: width, height: nil)).height }
        heights[1] = min(heights[1], max(80, room - heights[0] - heights[2] - Self.gap))
        return heights
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        CGSize(width: proposal.width ?? 0, height: heights(subviews, width: proposal.width).reduce(Self.gap, +))
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var y = bounds.minY
        for (index, height) in heights(subviews, width: bounds.width).enumerated() {
            subviews[index].place(at: CGPoint(x: bounds.minX, y: y), proposal: .init(width: bounds.width, height: height))
            y += height + (index == 0 ? Self.gap : 0)
        }
    }
}

private struct QuestionCard: View {
    let question: Panel.Question
    @Environment(Panel.self) private var panel

    var body: some View {
        PanelCard(text: question.text) {
            if let action = question.action {
                Button(action, role: .destructive) { panel.answer(true) }
                Button("Cancel", role: .cancel) { panel.answer(false) }
            } else {
                Button("OK") { panel.answer(true) }
            }
        }
    }
}

/// What a page is about when it has one thing to say: a symbol, a line, and what to do.
struct PanelSign: View {
    let title: String
    let line: String
    let symbol: String
    var colour: Color = .orange

    var body: some View {
        VStack(spacing: 8) {
            Image(systemName: symbol).symbolRenderingMode(.monochrome).font(.system(size: 30)).foregroundStyle(colour).exactColour()
                .frame(height: 40).accessibilityHidden(true)
            Text(title).font(.title3.weight(.semibold)).accessibilityAddTraits(.isHeader)
            Text(line).foregroundStyle(.secondary).textSelection(.enabled)
        }
        .multilineTextAlignment(.center)
        .fixedSize(horizontal: false, vertical: true)
        .frame(maxWidth: .infinity)
        .padding(.vertical, 14)
    }
}

/// News or a question, above the list it is about. In place, so nothing covers the panel.
struct PanelCard<Buttons: View>: View {
    let text: String
    var symbol = "exclamationmark.triangle"
    var colour: Color = .orange
    @ViewBuilder let buttons: Buttons

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Label {
                Text(text).fixedSize(horizontal: false, vertical: true).textSelection(.enabled)
            } icon: {
                Image(systemName: symbol).foregroundStyle(colour).exactColour()
            }
            HStack { buttons }.buttonBorderShape(.capsule)
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.quaternary, in: .rect(cornerRadius: 12))
    }
}

/// A setting or a fact, with its button at the right.
struct PanelRow<Control: View>: View {
    let symbol: String
    var colour: Color = .secondary
    let title: String
    var detail: String?
    @ViewBuilder let control: Control

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: symbol).symbolRenderingMode(.monochrome).foregroundStyle(colour).exactColour().frame(width: 24).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 1) {
                Text(title).fontWeight(.semibold)
                if let detail {
                    Text(detail).font(.subheadline).foregroundStyle(.secondary).monospacedDigit().fixedSize(horizontal: false, vertical: true)
                }
            }
            Spacer(minLength: 8)
            control.buttonBorderShape(.capsule)
        }
        .frame(minHeight: 40)
    }
}

/// A row that leads to another page.
struct PanelLink: View {
    let symbol: String
    var colour: Color = .secondary
    let title: String
    var detail: String?
    let open: () -> Void

    var body: some View {
        Button(action: open) {
            PanelRow(symbol: symbol, colour: colour, title: title, detail: detail) {
                Image(systemName: "chevron.right").imageScale(.small).foregroundStyle(.secondary).accessibilityHidden(true)
            }
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
    }
}

extension View {
    /// A picker as a switch over the whole width. Grey where it is chosen: the system's blue reads as a button.
    func panelSwitch() -> some View {
        pickerStyle(.segmented).labelsHidden().controlSize(.large).buttonSizing(.flexible).tint(Color(nsColor: .darkGray))
    }
}
