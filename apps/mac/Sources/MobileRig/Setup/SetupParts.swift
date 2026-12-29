import MobileRigSetup
import SwiftUI

/// The six digits, in two groups of three.
struct CodeBoxes: View {
    let code: String
    /// The box the next digit goes in.
    var isTyping = false
    var isWrong = false

    var body: some View {
        let digits = Array(code)
        HStack(spacing: 6) {
            ForEach(0..<6, id: \.self) { place in
                Text(place < digits.count ? String(digits[place]) : " ")
                    .font(.system(size: 24, weight: .semibold).monospacedDigit())
                    .frame(width: 38, height: 48)
                    .background(.quaternary.opacity(0.7), in: .rect(cornerRadius: 10))
                    .overlay {
                        if isWrong {
                            RoundedRectangle(cornerRadius: 10).strokeBorder(.red, lineWidth: 1.5)
                        } else if isTyping, place == digits.count {
                            RoundedRectangle(cornerRadius: 10).strokeBorder(.blue, lineWidth: 2)
                        }
                    }
                    .padding(.leading, place == 3 ? 8 : 0)
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Code")
        .accessibilityValue(digits.map(String.init).joined(separator: " "))
    }
}

/// "1:24 left"
struct TimeLeft: View {
    let until: Date
    var more = ""

    var body: some View {
        Label {
            Text("\(Text(timerInterval: Date.now...max(until, .now), countsDown: true)) left\(more)").monospacedDigit()
        } icon: {
            Image(systemName: "clock")
        }
        .foregroundStyle(.secondary)
    }
}

extension [SetupStep] {
    private var finished: Int { count { $0.state == .done } }
    private var whole: Int { isEmpty ? RigSetup.steps.count : count }
    /// "Step 3 of 6"
    var place: String { "Step \(Swift.min(finished + 1, whole)) of \(whole)" }
    /// Every step on the rig has finished.
    var isDone: Bool { !isEmpty && finished == count }
    /// 0 to 1, with how far the step at work is.
    var done: Double { (Double(finished) + (first { $0.state == .going }?.part ?? 0)) / Double(whole) }
}

/// The steps the rig takes by itself, the same on both Macs.
struct SetupSteps: View {
    let steps: [SetupStep]

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            DoneBar(done: steps.done)
            ForEach(steps) { step in
                HStack(alignment: .firstTextBaseline, spacing: 10) {
                    mark(of: step).frame(width: 16)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(step.title).foregroundStyle(step.state == .waiting ? .secondary : .primary)
                        if step.state == .going || step.state == .failed, let detail = step.detail {
                            Text(detail).font(.subheadline).foregroundStyle(.secondary).monospacedDigit().lineLimit(4).textSelection(.enabled)
                        }
                    }
                }
                .accessibilityElement(children: .combine)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    @ViewBuilder private func mark(of step: SetupStep) -> some View {
        switch step.state {
        case .waiting: Image(systemName: "circle.fill").font(.system(size: 4)).foregroundStyle(.secondary).accessibilityLabel("Waiting")
        case .going: Image(systemName: "circle").foregroundStyle(.blue).exactColour().accessibilityLabel("Under way")
        case .done: Image(systemName: "checkmark").foregroundStyle(.green).exactColour().accessibilityLabel("Done")
        case .failed: Image(systemName: "xmark").foregroundStyle(.red).exactColour().accessibilityLabel("Failed")
        }
    }
}
