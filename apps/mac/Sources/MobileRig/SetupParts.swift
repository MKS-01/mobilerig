import MobileRigSetup
import ServiceManagement
import SwiftUI

/// Every page of the first run: what it is about at the top, what to press at the bottom.
struct SetupPage<Content: View, Buttons: View>: View {
    let title: String
    let words: String
    /// A page with one thing on it is centred; a page with a list is not.
    var isCentred = true
    var hasIcon = false
    @ViewBuilder let content: Content
    @ViewBuilder let buttons: Buttons

    var body: some View {
        VStack(spacing: 0) {
            if hasIcon {
                Image(nsImage: NSApp.applicationIconImage).resizable().frame(width: 64, height: 64).padding(.bottom, 10).accessibilityHidden(true)
            }
            VStack(alignment: isCentred ? .center : .leading, spacing: 6) {
                Text(title).font(.title.weight(.bold)).accessibilityAddTraits(.isHeader)
                Text(words).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            .multilineTextAlignment(isCentred ? .center : .leading)
            .frame(maxWidth: .infinity, alignment: isCentred ? .center : .leading)
            content.frame(maxWidth: .infinity, maxHeight: .infinity)
            HStack(spacing: 10) { buttons }
                .buttonStyle(.bordered)
                .buttonBorderShape(.capsule)
                .controlSize(.large)
                .frame(minHeight: 30)
        }
        .padding(.init(top: 44, leading: 36, bottom: 28, trailing: 36))
    }
}

/// One symbol for how things stand.
struct SetupSign: View {
    let symbol: String
    let colour: Color

    var body: some View {
        Image(systemName: symbol)
            .symbolRenderingMode(.monochrome)
            .font(.system(size: 30, weight: .regular))
            .foregroundStyle(colour)
            .exactColour()
            .frame(width: 76, height: 76)
            .background(.quaternary.opacity(0.6), in: .circle)
            .accessibilityHidden(true)
    }
}

/// The six digits, in two groups of three.
struct CodeBoxes: View {
    let code: String
    /// The box the next digit goes in.
    var isTyping = false
    var isWrong = false

    var body: some View {
        let digits = Array(code)
        HStack(spacing: 8) {
            ForEach(0..<6, id: \.self) { place in
                Text(place < digits.count ? String(digits[place]) : " ")
                    .font(.system(size: 30, weight: .semibold).monospacedDigit())
                    .frame(width: 50, height: 62)
                    .background(.quaternary.opacity(0.7), in: .rect(cornerRadius: 12))
                    .overlay {
                        if isWrong {
                            RoundedRectangle(cornerRadius: 12).strokeBorder(.red, lineWidth: 1.5)
                        } else if isTyping, place == digits.count {
                            RoundedRectangle(cornerRadius: 12).strokeBorder(.blue, lineWidth: 2)
                        }
                    }
                    .padding(.leading, place == 3 ? 10 : 0)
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

/// How the app stays at hand on the Mac the person works on.
struct StayToggles: View {
    @AppStorage("showsMenuBarIcon") private var showsMenuBarIcon = true
    @State private var opensAtLogin = SMAppService.mainApp.status == .enabled

    var body: some View {
        Group {
            row("Keep it in the menu bar", $showsMenuBarIcon)
            row("Open at login", $opensAtLogin)
        }
        .labelsHidden()
        .toggleStyle(.switch)
        .onChange(of: opensAtLogin) { _, opens in
            guard opens != (SMAppService.mainApp.status == .enabled) else { return }
            do { try opens ? SMAppService.mainApp.register() : SMAppService.mainApp.unregister() } catch { opensAtLogin.toggle() }
        }
    }

    private func row(_ title: String, _ isOn: Binding<Bool>) -> some View {
        HStack {
            Text(title).accessibilityHidden(true)
            Spacer(minLength: 16)
            Toggle(title, isOn: isOn).controlSize(.small)
        }
    }
}

extension [SetupStep] {
    private var finished: Int { count { $0.state == .done } }
    private var whole: Int { isEmpty ? RigSetup.steps.count : count }
    /// "step 3 of 6"
    var place: String { "step \(Swift.min(finished + 1, whole)) of \(whole)" }
    /// "3/6"
    var short: String { "\(Swift.min(finished + 1, whole))/\(whole)" }
    /// 0 to 1, with how far the step at work is.
    var done: Double { (Double(finished) + (first { $0.state == .going }?.part ?? 0)) / Double(whole) }
}

/// The steps the rig takes by itself, the same on both Macs.
struct SetupSteps: View {
    let steps: [SetupStep]

    var body: some View {
        VStack(spacing: 0) {
            ForEach(steps) { step in
                Divider()
                VStack(spacing: 7) {
                    HStack {
                        Text(step.title).foregroundStyle(step.state == .waiting ? .secondary : .primary)
                        Spacer(minLength: 12)
                        state(of: step).font(.subheadline).foregroundStyle(.secondary).monospacedDigit().lineLimit(1)
                    }
                    if step.state == .going {
                        if let part = step.part { DoneBar(done: part) } else { WaitingBar() }
                    }
                    if step.state == .failed, let why = step.detail {
                        Text(why).font(.subheadline).foregroundStyle(.secondary).lineLimit(3).textSelection(.enabled)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                }
                .padding(.vertical, 10)
                .accessibilityElement(children: .combine)
            }
        }
    }

    @ViewBuilder private func state(of step: SetupStep) -> some View {
        switch step.state {
        case .waiting: Text("waiting")
        case .going: Text(step.detail ?? "")
        case .done: Verdict(word: "done", symbol: "checkmark", colour: .green)
        case .failed: Verdict(word: "failed", symbol: "xmark", colour: .red)
        }
    }
}
