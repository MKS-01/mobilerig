import MobileRigTools
import SwiftUI

/// Who holds which port on this Mac, and for which project.
struct PortsTab: View {
    @State private var all: [Listener]?
    @State private var stopping: Set<Listener.ID> = []
    @State private var showsOthers = false
    @Environment(Panel.self) private var panel
    @Environment(SharedPorts.self) private var shared

    var body: some View {
        Group {
            if let all {
                let tools = all.filter(\.isDevTool), others = all.filter { !$0.isDevTool }
                // Switched on, with nothing there now: still here, to be switched off.
                let idle = shared.ports.subtracting(tools.compactMap(shareable)).sorted()
                if tools.isEmpty, idle.isEmpty {
                    PanelSign(title: "No dev tools running", line: "Metro, Gradle and others show here with their port and project.", symbol: "network", colour: .secondary)
                }
                VStack(spacing: 6) {
                    ForEach(tools) { one in
                        row(one)
                        if let port = shareable(one) { problem(port) }
                    }
                    ForEach(idle, id: \.self) { port in
                        PanelRow(symbol: "bolt.horizontal", title: "Port \(port)", detail: "Nothing is running on it") { sharing(port) }
                        problem(port)
                    }
                }
                if !idle.isEmpty || tools.contains(where: { shareable($0) != nil }) {
                    Hint("Switch one on and your devices reach it as localhost, on the spare Mac too.")
                }
                if !others.isEmpty {
                    Divider()
                    DisclosureGroup(isExpanded: $showsOthers) {
                        VStack(spacing: 6) { ForEach(others) { row($0) } }.padding(.top, 6)
                    } label: {
                        TabHeading("Other programs · \(others.count)")
                    }
                }
            } else {
                Looking("Looking for ports")
            }
        }
        .task {
            while !Task.isCancelled {
                all = await Listeners.now()
                try? await Task.sleep(for: .seconds(2))
            }
        }
    }

    private func row(_ one: Listener) -> some View {
        PanelRow(symbol: symbol(one.tool), colour: one.isDevTool ? .blue : .secondary, title: title(one), detail: detail(one)) {
            if stopping.contains(one.id) {
                ProgressView().controlSize(.small)
            } else if !one.isApp {
                if let port = shareable(one) { sharing(port) }
                RowButton(symbol: "stop.fill", label: "Stop \(title(one))") { stop(one) }
            }
        }
        .lineLimit(1)
        .help(one.project?.path(percentEncoded: false) ?? "")
    }

    /// The port devices can be let in to: a dev server's, not that of a build or a device.
    private func shareable(_ one: Listener) -> Int? {
        guard one.isDevTool, one.tool.hasFixedPort, one.tool != .adb, one.tool != .emulator, let port = one.ports.first else { return nil }
        return SharedPorts.canShare(port) ? port : nil
    }

    private func sharing(_ port: Int) -> some View {
        Toggle("Let devices use port \(port)", isOn: Binding(get: { shared.ports.contains(port) }, set: { shared.share(port, $0) }))
            .toggleStyle(.switch).labelsHidden().controlSize(.mini).tint(Color(nsColor: .darkGray))
            .help("Let devices use port \(port) as localhost")
    }

    @ViewBuilder private func problem(_ port: Int) -> some View {
        if let words = shared.problem(with: port) { Hint(words) }
    }

    private func title(_ one: Listener) -> String {
        guard one.tool.hasFixedPort, let first = one.ports.first else { return one.tool.name }
        return "\(one.tool.name) · \(first)" + (one.ports.count > 1 ? " +\(one.ports.count - 1)" : "")
    }

    private func detail(_ one: Listener) -> String {
        if let port = shareable(one), shared.ports.contains(port) {
            return [one.project?.lastPathComponent, shared.words(for: port)].compactMap(\.self).joined(separator: " · ")
        }
        let ran = Duration.seconds(max(60, -one.started.timeIntervalSinceNow)).formatted(.units(allowed: [.days, .hours, .minutes], width: .narrow, maximumUnitCount: 1))
        return [one.project?.lastPathComponent, ran, Int64(one.memoryBytes).formatted(.byteCount(style: .memory))].compactMap(\.self).joined(separator: " · ")
    }

    private func symbol(_ tool: Tool) -> String {
        switch tool {
        case .metro, .expo, .flutter: "bolt.horizontal"
        case .gradle, .kotlin: "hammer"
        case .adb: "link"
        case .emulator: "smartphone"
        case .other: "terminal"
        }
    }

    private func stop(_ one: Listener) {
        Task {
            // A dev server comes back with one command; these may hold work.
            switch one.tool {
            case .emulator: guard await panel.ask("Stop the emulator on \(one.ports[0])?\nIt shuts down, as from Devices.", do: "Stop") else { return }
            case .other: guard await panel.ask("Stop \(title(one))?\nAnything it has not saved is lost.", do: "Stop") else { return }
            default: break
            }
            stopping.insert(one.id)
            var isGone = await Listeners.stop(one)
            stopping.remove(one.id)
            if !isGone, await panel.ask("\(one.tool.name) did not stop. Force it?\nWhat it was doing is lost.", do: "Force Stop") {
                isGone = await Listeners.stop(one, force: true)
                if !isGone { _ = await panel.ask("\(one.tool.name) could not be stopped.") }
            }
            all = await Listeners.now()
        }
    }
}
