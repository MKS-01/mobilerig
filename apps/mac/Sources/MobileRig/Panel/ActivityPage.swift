import MobileRigSetup
import MobileRigStream
import SwiftUI

/// What a Mac's processor, graphics and memory do now and did in the last minute, as macmon and the kernel say it.
struct MacLoad {
    struct Sample: Identifiable {
        let at: Date
        /// Shares, 0 to 1. Nil while macmon has not answered.
        let cpu, gpu: Double?
        let memory: Double
        var id: Date { at }
    }

    struct Use: Identifiable {
        let id, name, symbol: String
        let colour: Color
        /// Of the whole Mac, 0 to 1.
        let cpu: Double?
        let bytes: Int?
    }

    static let span: TimeInterval = 60

    private(set) var memory: RigActivity.Memory?
    private(set) var hardware: RigActivity.Hardware?
    private(set) var samples: [Sample] = []
    /// Asked twice in a row with no answer: most likely it is not installed there.
    var lacksMacmon: Bool { misses > 1 }
    private var misses = 0

    /// `asked`: whether macmon was to answer too.
    mutating func add(_ memory: RigActivity.Memory?, _ hardware: RigActivity.Hardware?, asked: Bool, at now: Date = .now) {
        guard let memory else { return }
        self.memory = memory
        if asked { (self.hardware, misses) = (hardware, hardware == nil ? misses + 1 : 0) }
        samples.removeAll { now.timeIntervalSince($0.at) > Self.span + 5 }
        samples.append(
            .init(
                at: now, cpu: hardware.map { $0.cpuPct / 100 }, gpu: hardware.map { $0.gpu.pct / 100 },
                memory: Double(memory.usedBytes) / Double(max(1, memory.totalBytes))))
    }
}

private extension Double {
    var share: String { formatted(.percent.precision(.fractionLength(0))) }
}

/// Under a memory bar: how busy and warm the Mac is. Opens the page with the rest.
struct LoadLine: View {
    let load: MacLoad
    /// Where macmon would be installed: "" here, " on the spare Mac".
    var place = ""
    let open: () -> Void

    var body: some View {
        Button(action: open) {
            HStack(spacing: 14) {
                if load.lacksMacmon {
                    Hint("For CPU and GPU, run “brew install macmon”\(place).")
                } else {
                    fact("CPU", load.hardware.map { ($0.cpuPct / 100).share })
                    fact("GPU", load.hardware.map { ($0.gpu.pct / 100).share })
                    if load.hardware == nil || load.hardware?.tempC.cpu != nil {
                        fact("Chip", load.hardware?.tempC.cpu.map { "\(Int($0.rounded())) °C" })
                    }
                }
                Spacer(minLength: 0)
                Chevron()
            }
            .font(.body).monospacedDigit()
            .frame(minHeight: 24)
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        // Easier to hit than the words are tall, without more room around them.
        .padding(.vertical, -4)
        .help("Activity of the last minute")
    }

    /// The line keeps its place until the first answer is here.
    private func fact(_ name: String, _ value: String?) -> some View {
        HStack(spacing: 5) {
            Text(name).foregroundStyle(.secondary)
            Text(value ?? "–")
        }
        .accessibilityElement(children: .combine)
    }
}

/// All of it: graphs of the last minute, and which device uses how much.
struct ActivityPage: View {
    let title: String
    let load: MacLoad
    let uses: [MacLoad.Use]
    /// It stopped answering: what it did before is no longer the last minute.
    var isAway = false
    let back: () -> Void

    var body: some View {
        PanelPage(title: "Activity", detail: "\(title) · last minute", back: back) {
            if isAway {
                PanelSign(title: "\(title) does not answer", line: "Its activity shows again once it does.", symbol: "exclamationmark.triangle")
            } else if let memory = load.memory {
                if !load.lacksMacmon {
                    graph("CPU", load.hardware.map { ($0.cpuPct / 100).share }, load.hardware.map(cores), .blue, \.cpu)
                    graph("GPU", load.hardware.map { ($0.gpu.pct / 100).share }, load.hardware.map { $0.gpu.mhz == 0 ? "Idle" : "\($0.gpu.mhz.formatted()) MHz" }, .blue, \.gpu)
                }
                graph("Memory", "\(memory.usedBytes.memoryGB) of \(memory.totalBytes.memoryGB) GB", split(memory), memory.pressure.colour) { $0.memory }
                facts(memory)
                if load.lacksMacmon { Hint("macmon does not answer on \(title). If it is not installed, run “brew install macmon” there.") }
                Divider()
                table
            } else {
                Looking("Looking at \(title)")
            }
        } foot: {
        }
    }

    private func graph(_ name: String, _ value: String?, _ detail: String?, _ colour: Color, _ share: @escaping (MacLoad.Sample) -> Double?) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text(name).fontWeight(.semibold)
                Spacer()
                Text(value ?? "–").foregroundStyle(.secondary)
            }
            MinuteGraph(points: load.samples.map { ($0.at, share($0)) }, colour: colour)
            Hint(detail ?? " ")
        }
        .monospacedDigit()
        .accessibilityElement(children: .combine)
    }

    /// The kinds a chip has, in the words Apple uses for them.
    private func cores(_ hardware: RigActivity.Hardware) -> String {
        [(hardware.p, "P"), (hardware.e, "E")].filter { $0.0.cores > 0 }.map { kind, usual in
            let word = switch kind.label ?? usual {
            case "S": "Super"
            case "E": "Efficiency"
            default: "Performance"
            }
            return "\(word) \((kind.pct / 100).share)"
        }.joined(separator: " · ")
    }

    private func split(_ memory: RigActivity.Memory) -> String {
        func gb(_ bytes: Int) -> String {
            let size = Double(bytes) / 1_073_741_824
            return size.formatted(.number.precision(.fractionLength(size < 0.05 || size >= 10 ? 0 : 1)))
        }
        return "Apps \(gb(memory.appBytes)) · Wired \(gb(memory.wiredBytes)) · Compressed \(gb(memory.compressedBytes)) · Swap \(gb(memory.swapUsedBytes)) GB"
    }

    private func facts(_ memory: RigActivity.Memory) -> some View {
        HStack(spacing: 0) {
            if let heat = load.hardware?.tempC.cpu { fact("Chip", "\(Int(heat.rounded())) °C") }
            if let power = load.hardware?.power.totalW { fact("Chip power", "\(power.formatted(.number.precision(.fractionLength(power < 10 ? 1 : 0)))) W") }
            if let fans = load.hardware?.fansRpm { fact("Fans", fans == 0 ? "off" : "\(fans.formatted()) rpm") }
            fact("Pressure", memory.pressure.word)
        }
    }

    private func fact(_ name: String, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Hint(name)
            Text(value).fontWeight(.semibold).monospacedDigit()
        }
        .lineLimit(1)
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }

    private var table: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 0) {
                TabHeading("What uses it")
                Spacer()
                Hint("CPU").frame(width: 50, alignment: .trailing)
                Hint("Memory").frame(width: 66, alignment: .trailing)
            }
            ForEach(uses) { use in
                HStack(spacing: 0) {
                    RowIcon(symbol: use.symbol, colour: use.colour).padding(.trailing, 12)
                    Text(use.name).lineLimit(1)
                    Spacer(minLength: 8)
                    Text(use.cpu?.share ?? "–").foregroundStyle(.secondary).frame(width: 50, alignment: .trailing)
                    Text(use.bytes?.formatted(.byteCount(style: .memory)) ?? "–").foregroundStyle(.secondary).frame(width: 66, alignment: .trailing)
                }
                .monospacedDigit()
                .frame(minHeight: 20)
                .accessibilityElement(children: .combine)
            }
        }
    }
}

/// The last minute, with now at the right edge. Time nobody looked at is left empty: a line across it would be made up.
private struct MinuteGraph: View {
    let points: [(at: Date, share: Double?)]
    let colour: Color

    private var stretches: [[(at: Date, share: Double)]] {
        var all: [[(at: Date, share: Double)]] = [[]]
        for point in points {
            if point.share == nil || all.last?.last.map({ point.at.timeIntervalSince($0.at) > 15 }) == true { all.append([]) }
            if let share = point.share { all[all.count - 1].append((point.at, share)) }
        }
        return all.filter { !$0.isEmpty }
    }

    var body: some View {
        GeometryReader { space in
            let size = space.size, now = points.last?.at ?? .now
            let lines = stretches.map { stretch in
                stretch.map { point in
                    CGPoint(
                        x: size.width * max(0, 1 - now.timeIntervalSince(point.at) / MacLoad.span),
                        y: size.height * (1 - min(1, max(0, point.share))))
                }
            }
            Path { path in
                for line in lines {
                    path.move(to: CGPoint(x: line[0].x, y: size.height))
                    line.forEach { path.addLine(to: $0) }
                    path.addLine(to: CGPoint(x: line[line.count - 1].x, y: size.height))
                }
            }
            .fill(colour.opacity(0.18))
            Path { path in lines.forEach { path.addLines($0) } }
                .stroke(colour, style: .init(lineWidth: 1.5, lineCap: .round, lineJoin: .round))
        }
        .frame(height: 36)
        // None and all of it.
        .overlay(alignment: .bottom) { Rectangle().fill(.quaternary).frame(height: 1) }
        .overlay(alignment: .top) { Rectangle().fill(.quaternary).frame(height: 1) }
        .exactColour()
        .accessibilityHidden(true)
    }
}

extension RigModel {
    /// The devices by name, then all the rest in one row, as the server sums it.
    var uses: [MacLoad.Use] {
        let cores = load.hardware?.cores ?? 0
        return (activity?.workloads ?? []).map { one in
            let known = device(one.id)
            let isRest = one.kind == "system"
            return .init(
                id: one.id, name: isRest ? "Everything else" : known?.name ?? one.name,
                symbol: isRest ? (isHere ? "laptopcomputer" : "macmini") : known?.symbol ?? "smartphone",
                colour: isRest ? .secondary : known?.platform.colour ?? .secondary,
                cpu: cores == 0 ? nil : one.cpuPct.map { Double($0) / 100 / Double(cores) }, bytes: one.memBytes)
        }
    }
}

extension HostStats {
    /// The rig about itself. A simulator's processes can't be told apart here, so they are in the rest.
    var uses: [MacLoad.Use] {
        let cores = Double(hardware?.cores ?? 0)
        let known = devices.map { one in
            MacLoad.Use(
                id: one.id, name: one.name, symbol: one.platform.symbol, colour: one.platform.colour,
                cpu: cores == 0 ? nil : one.cpuPct.map { $0 / 100 / cores }, bytes: one.bytes)
        }
        let rest = MacLoad.Use(
            id: "system", name: devices.contains { $0.platform == .ios } ? "Simulators and the rest" : "Everything else", symbol: "macmini", colour: .secondary,
            cpu: hardware.map { max(0, $0.cpuPct / 100 - known.compactMap(\.cpu).reduce(0, +)) },
            bytes: memory.map { max(0, $0.usedBytes - known.compactMap(\.bytes).reduce(0, +)) })
        return known + [rest]
    }
}
