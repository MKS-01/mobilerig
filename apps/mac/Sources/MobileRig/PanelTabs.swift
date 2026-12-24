import MobileRigStream
import SwiftUI

struct TabHeading: View {
    let text: String
    init(_ text: String) { self.text = text }

    var body: some View {
        Text(text).font(.subheadline.weight(.semibold)).foregroundStyle(.secondary)
    }
}

/// The projects on the rig, each with its last build.
struct BuildsTab: View {
    let rig: RigModel
    @Environment(Panel.self) private var panel

    var body: some View {
        Group {
            if rig.isPaused { PausedNote(rig: rig) }
            if let problem = rig.buildProblem { PanelCard(text: problem) { Button("OK") { rig.buildProblem = nil } } }
            if let sending = rig.sending {
                HStack(spacing: 8) {
                    ProgressView().controlSize(.small)
                    Text("Sending \(sending)").foregroundStyle(.secondary)
                }
            }
            if rig.hasProjectList, rig.projects.isEmpty {
                PanelSign(title: "Build on the spare Mac", line: "Your Mac stays free while an Android app builds.", symbol: "shippingbox", colour: .secondary)
                step(1, "Choose your project’s folder", "It has to be a git repository")
                step(2, "Let AI set it up", "One click: your agent writes mobilerig.toml")
                step(3, "Check the commands, then build", "Nothing runs before you have seen them")
            }
            ForEach(rig.projects, id: \.self) { project in
                let last = rig.builds.first { $0.project == project }
                Button { panel.page = .project(project) } label: {
                    VStack(spacing: 6) {
                        BuildRow(title: project, build: last) {
                            if let last { BuildResult(build: last).font(.subheadline) }
                            Image(systemName: "chevron.right").imageScale(.small).foregroundStyle(.secondary).accessibilityHidden(true)
                        }
                        if last?.status == .running { WaitingBar() }
                    }
                    .contentShape(.rect)
                }
                .buttonStyle(.plain)
                Divider()
            }
            Button(rig.hasProjectList && rig.projects.isEmpty ? "Choose a folder…" : "Add a project…") { rig.addProject(in: panel) }
                .buttonBorderShape(.capsule)
                .disabled(rig.sending != nil || rig.isPaused)
        }
        .task { await rig.watchBuilds() }
    }

    private func step(_ number: Int, _ title: String, _ detail: String) -> some View {
        PanelRow(symbol: "\(number).circle", title: title, detail: detail) {}
    }
}

/// One build: when and how long, with how it ended and what can be done to it at the right.
struct BuildRow<Trailing: View>: View {
    let title: String
    /// Nil for a project that was never built.
    let build: RigBuilds.Build?
    /// The rig can't be asked, so a running time would be a guess.
    var isAway = false
    @ViewBuilder let trailing: Trailing

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: "shippingbox").font(.title3).foregroundStyle(.secondary).frame(width: 24).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 1) {
                Text(title).fontWeight(.semibold)
                detail.font(.subheadline).foregroundStyle(.secondary).monospacedDigit()
            }
            .lineLimit(1)
            Spacer(minLength: 8)
            trailing
        }
        .frame(minHeight: 44)
        .help(build?.error ?? "")
    }

    private var detail: Text {
        guard let build else { return Text("Not built yet") }
        switch build.status {
        case .queued, .running where isAway: return Text(build.status == .queued ? "Was waiting" : "Was building")
        case .queued: return Text("Waiting")
        case .running: return Text("Building · \(Text(build.began, style: .timer))")
        case .passed, .failed, .canceled:
            let day = Calendar.current.isDateInToday(build.began)
            let parts = [
                day ? build.began.formatted(date: .omitted, time: .shortened) : build.began.formatted(.dateTime.day().month(.abbreviated)),
                build.took?.formatted(.units(allowed: [.minutes, .seconds], width: .narrow)),
                build.artifact.map { Int64($0.bytes).formatted(.byteCount(style: .file)) },
            ]
            return Text(parts.compactMap(\.self).joined(separator: " · "))
        }
    }
}

/// How a build ended.
struct BuildResult: View {
    let build: RigBuilds.Build

    var body: some View {
        switch build.status {
        case .passed: Verdict(word: "passed", symbol: "checkmark", colour: .green)
        case .failed: Verdict(word: "failed", symbol: "xmark", colour: .red)
        case .canceled: Text("stopped").foregroundStyle(.secondary)
        case .queued, .running: EmptyView()
        }
    }
}

/// The rig's memory, how busy and warm it is, and which Macs are paired with it.
struct RigTab: View {
    let rig: RigModel

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            if let memory = rig.activity?.memory { MemoryBar(memory: memory, devices: rig.activity?.capacity?.devicesBytes ?? 0) }
            VStack(spacing: 14) {
                if let status = rig.status {
                    row("Processor", status.cpu.formatted(.percent.precision(.fractionLength(0))))
                }
                if let heat = rig.activity?.hardware?.tempC.cpu {
                    row("Temperature", "\(Int(heat.rounded())) °C")
                }
                if let status = rig.status {
                    row("Rig service up for", Duration.seconds(status.uptimeS)
                        .formatted(.units(allowed: [.days, .hours, .minutes], width: .wide, maximumUnitCount: 1)))
                }
            }
            .monospacedDigit()
            if let peers = rig.status?.peers, !peers.isEmpty {
                Divider()
                VStack(alignment: .leading, spacing: 4) {
                    TabHeading("Macs on this rig")
                    ForEach(peers, id: \.name) { MacRow(name: rig.title(of: $0), isThis: $0.name == rig.callsign) }
                }
            }
            Text("Pause, Kill and idle time are set on the rig.").font(.subheadline).foregroundStyle(.secondary)
        }
        .task { await rig.watchStatus() }
    }

    private func row(_ name: String, _ value: String) -> some View { FactRow(name: name, value: value) }
}

/// A name, and what it is now.
struct FactRow: View {
    let name: String
    let value: String

    var body: some View {
        HStack {
            Text(name)
            Spacer()
            Text(value).foregroundStyle(.secondary)
        }
        .accessibilityElement(children: .combine)
    }
}

/// A Mac paired with the rig.
struct MacRow: View {
    let name: String
    let isThis: Bool

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: "laptopcomputer").symbolRenderingMode(.monochrome).font(.title3).frame(width: 24).accessibilityHidden(true)
            Text(name).fontWeight(.semibold)
            Spacer()
            if isThis { Text("This Mac").font(.subheadline).foregroundStyle(.secondary) }
        }
        .frame(minHeight: 36)
        .accessibilityElement(children: .combine)
    }
}

struct MemoryBar: View {
    let memory: RigActivity.Memory
    let devices: Int
    var capacity: RigActivity.Capacity?
    /// The bar alone, at the foot of the devices.
    var isShort = false
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        let ours = min(devices, memory.usedBytes)
        let system = memory.usedBytes - ours
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("Memory").fontWeight(.semibold)
                Spacer()
                Text("\(gigabytes(memory.usedBytes)) of \(gigabytes(memory.totalBytes)) GB\(room)").foregroundStyle(.secondary)
            }
            PartsBar(parts: [
                .init(id: "Devices", amount: Double(ours), fill: devicesFill),
                .init(id: "System", amount: Double(system), fill: systemFill),
                .init(id: "Free", amount: Double(max(0, memory.totalBytes - memory.usedBytes)), fill: AnyShapeStyle(.quaternary)),
            ])
            if !isShort {
                HStack(spacing: 14) {
                    key("Devices", devicesFill)
                    key("System", systemFill)
                    key("Free", .quaternary)
                    Spacer(minLength: 0)
                    Verdict(word: "\(word) pressure", symbol: symbol, colour: colour)
                }
                .font(.subheadline)
                .foregroundStyle(.secondary)
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Memory: \(gigabytes(memory.usedBytes)) of \(gigabytes(memory.totalBytes)) gigabytes used, \(gigabytes(ours)) by devices, \(word) pressure\(room)")
        .animation(.easeOut(duration: 0.2), value: memory.pressure)
    }

    /// How many more devices fit.
    private var room: String {
        guard let capacity else { return "" }
        return capacity.running >= capacity.max ? " · full" : " · room for \(capacity.max - capacity.running)"
    }

    /// Follows macOS memory pressure, as in Activity Monitor; the word and symbol say it without colour.
    private var colour: Color {
        switch memory.pressure {
        case .normal: .green
        case .warn: .yellow
        case .critical: .red
        }
    }

    /// Large areas of a system colour glare on a dark panel and fade on a light one.
    private var devicesFill: AnyShapeStyle { scheme == .dark ? AnyShapeStyle(colour.secondary) : AnyShapeStyle(colour) }
    private var systemFill: AnyShapeStyle { scheme == .dark ? AnyShapeStyle(colour.tertiary) : AnyShapeStyle(colour.secondary) }

    private var word: String {
        switch memory.pressure {
        case .normal: "normal"
        case .warn: "high"
        case .critical: "critical"
        }
    }

    private var symbol: String {
        switch memory.pressure {
        case .normal: "checkmark"
        case .warn: "exclamationmark.triangle"
        case .critical: "exclamationmark.octagon"
        }
    }

    private func gigabytes(_ bytes: Int) -> Int { Int((Double(bytes) / 1_073_741_824).rounded()) }

    private func key(_ name: String, _ style: some ShapeStyle) -> some View {
        HStack(spacing: 6) {
            Circle().fill(style).frame(width: 7, height: 7)
            Text(name)
        }
    }
}
