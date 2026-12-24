import MobileRigStream
import SwiftUI

struct TabHeading: View {
    let text: String
    init(_ text: String) { self.text = text }

    var body: some View {
        Text(text).font(.subheadline.weight(.semibold)).foregroundStyle(.secondary)
    }
}

/// The build that is going with its last lines, and the ones before it.
struct BuildsTab: View {
    let rig: RigModel
    @State private var note: String?

    var body: some View {
        let going = rig.builds.filter(\.isGoing)
        let earlier = rig.builds.filter { !$0.isGoing }.prefix(4)
        VStack(alignment: .leading, spacing: 14) {
            if rig.isPaused { PausedNote(rig: rig) }
            if rig.builds.isEmpty, !rig.isPaused {
                Text("No builds yet. Add a project with the Build menu in All devices.").foregroundStyle(.secondary)
            }
            ForEach(going) { build in
                VStack(spacing: 8) {
                    BuildRow(build: build) {
                        Button("Stop") { Task { await rig.cancel(build) } }
                            .buttonBorderShape(.capsule)
                            .accessibilityLabel("Stop building \(build.project)")
                    }
                    if build.status == .running { WaitingBar() }
                }
            }
            if let note { Text(note).font(.subheadline).foregroundStyle(.secondary) }
            if !rig.log.isEmpty {
                Text(rig.log.joined(separator: "\n"))
                    .font(.caption.monospaced())
                    .lineLimit(4)
                    .truncationMode(.tail)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(12)
                    .background(.quaternary, in: .rect(cornerRadius: 12))
            }
            if !earlier.isEmpty {
                if !going.isEmpty { Divider() }
                VStack(alignment: .leading, spacing: 4) {
                    TabHeading("Earlier")
                    ForEach(earlier) { build in
                        BuildRow(build: build) {
                            BuildResult(build: build).font(.subheadline)
                            if build.status == .passed, build.artifact != nil {
                                InstallBuildMenu(rig: rig, build: build, note: $note, isCompact: true).buttonBorderShape(.capsule)
                            }
                        }
                    }
                }
            }
        }
        .task { await rig.watchBuilds() }
    }
}

/// One build: when, how long and how it ended, with what can be done to it at the right.
struct BuildRow<Trailing: View>: View {
    let build: RigBuilds.Build
    /// The project, unless the page already says it.
    var title: String?
    @ViewBuilder let trailing: Trailing

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: "shippingbox").font(.title3).foregroundStyle(.secondary).frame(width: 24).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 1) {
                Text(title ?? build.project).fontWeight(.semibold)
                detail.font(.subheadline).foregroundStyle(.secondary).monospacedDigit()
            }
            .lineLimit(1)
            Spacer(minLength: 8)
            trailing
        }
        .frame(minHeight: 44)
        .help(build.error ?? "")
    }

    private var detail: Text {
        switch build.status {
        case .queued: return Text("Waiting")
        case .running: return Text("Building · \(Text(build.began, style: .timer))")
        case .passed, .failed, .canceled:
            let day = Calendar.current.isDateInToday(build.began)
            let parts = [
                build.began.formatted(date: day ? .omitted : .abbreviated, time: .shortened),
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
    /// The window has a page of its own for them.
    var showsMacs = true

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
            if showsMacs, let peers = rig.status?.peers, !peers.isEmpty {
                Divider()
                VStack(alignment: .leading, spacing: 4) {
                    TabHeading("Macs on this rig")
                    ForEach(peers, id: \.name) { MacRow(name: rig.title(of: $0), isThis: $0.name == rig.callsign) }
                }
            }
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
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        let ours = min(devices, memory.usedBytes)
        let system = memory.usedBytes - ours
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("Memory").fontWeight(.semibold)
                Spacer()
                Text("\(gigabytes(memory.usedBytes)) of \(gigabytes(memory.totalBytes)) GB").foregroundStyle(.secondary)
            }
            PartsBar(parts: [
                .init(id: "Devices", amount: Double(ours), fill: devicesFill),
                .init(id: "System", amount: Double(system), fill: systemFill),
                .init(id: "Free", amount: Double(max(0, memory.totalBytes - memory.usedBytes)), fill: AnyShapeStyle(.quaternary)),
            ])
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
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Memory: \(gigabytes(memory.usedBytes)) of \(gigabytes(memory.totalBytes)) gigabytes used, \(gigabytes(ours)) by devices, \(word) pressure")
        .animation(.easeOut(duration: 0.2), value: memory.pressure)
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
