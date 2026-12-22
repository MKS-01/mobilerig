import LabStream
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

    var body: some View {
        let going = rig.builds.filter(\.isGoing)
        let earlier = rig.builds.filter { !$0.isGoing }.prefix(4)
        VStack(alignment: .leading, spacing: 14) {
            if rig.builds.isEmpty {
                Text("No builds yet. Run mml build in a project's folder.").foregroundStyle(.secondary)
            }
            ForEach(going) { build in
                VStack(spacing: 8) {
                    row(build) {
                        Button("Stop") { Task { await rig.cancel(build) } }
                            .buttonBorderShape(.capsule)
                            .accessibilityLabel("Stop building \(build.project)")
                    }
                    if build.status == .running { ProgressView().progressViewStyle(.linear).accessibilityHidden(true) }
                }
            }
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
                    ForEach(earlier) { build in row(build) { result(build).font(.subheadline) } }
                }
            }
        }
        .task { await rig.watchBuilds() }
    }

    private func row(_ build: RigBuilds.Build, @ViewBuilder trailing: () -> some View) -> some View {
        HStack(spacing: 12) {
            Image(systemName: "shippingbox").font(.title3).foregroundStyle(Legible(.green)).frame(width: 24).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 1) {
                Text(build.project).fontWeight(.semibold)
                detail(build).font(.subheadline).foregroundStyle(.secondary).monospacedDigit()
            }
            .lineLimit(1)
            Spacer(minLength: 8)
            trailing()
        }
        .frame(minHeight: 44)
        .help(build.error ?? "")
    }

    private func detail(_ build: RigBuilds.Build) -> Text {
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

    @ViewBuilder private func result(_ build: RigBuilds.Build) -> some View {
        switch build.status {
        case .passed: Label("passed", systemImage: "checkmark").foregroundStyle(Legible(.teal))
        case .failed: Label("failed", systemImage: "xmark").foregroundStyle(Legible(.red))
        default: Text("stopped").foregroundStyle(.secondary)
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
                    ForEach(peers, id: \.name) { peer in
                        HStack(spacing: 12) {
                            Image(systemName: "laptopcomputer").font(.title3).frame(width: 24).accessibilityHidden(true)
                            Text(peer.name).fontWeight(.semibold)
                            Spacer()
                            if peer.name == rig.callsign { Text("This Mac").font(.subheadline).foregroundStyle(.secondary) }
                        }
                        .frame(minHeight: 36)
                    }
                }
            }
        }
        .task { await rig.watchStatus() }
    }

    private func row(_ name: String, _ value: String) -> some View {
        HStack {
            Text(name)
            Spacer()
            Text(value).foregroundStyle(.secondary)
        }
        .accessibilityElement(children: .combine)
    }
}

private struct MemoryBar: View {
    let memory: RigActivity.Memory
    let devices: Int

    var body: some View {
        let ours = min(devices, memory.usedBytes)
        let system = memory.usedBytes - ours
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("Memory").fontWeight(.semibold)
                Spacer()
                Text("\(gigabytes(memory.usedBytes)) of \(gigabytes(memory.totalBytes)) GB").foregroundStyle(.secondary)
            }
            GeometryReader { space in
                let whole = space.size.width / Double(max(memory.totalBytes, 1))
                HStack(spacing: 2) {
                    Rectangle().fill(colour).frame(width: Double(ours) * whole)
                    Rectangle().fill(colour.opacity(0.45)).frame(width: Double(system) * whole)
                    Rectangle().fill(.quaternary)
                }
            }
            .frame(height: 10)
            .clipShape(.rect(cornerRadius: 3))
            HStack(spacing: 14) {
                key("Devices", colour)
                key("System", colour.opacity(0.45))
                key("Free", .quaternary)
                Spacer(minLength: 0)
                Label("\(word) pressure", systemImage: symbol).labelStyle(.titleAndIcon).foregroundStyle(colour)
            }
            .font(.subheadline)
            .foregroundStyle(.secondary)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Memory: \(gigabytes(memory.usedBytes)) of \(gigabytes(memory.totalBytes)) gigabytes used, \(gigabytes(ours)) by devices, \(word) pressure")
        .animation(.easeOut(duration: 0.2), value: memory.pressure)
    }

    /// Follows macOS memory pressure, as in Activity Monitor; the word and symbol say it without colour.
    private var colour: Legible {
        switch memory.pressure {
        case .normal: Legible(.teal)
        case .warn: Legible(.yellow)
        case .critical: Legible(.red)
        }
    }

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
            RoundedRectangle(cornerRadius: 2).fill(style).frame(width: 8, height: 8)
            Text(name)
        }
    }
}
