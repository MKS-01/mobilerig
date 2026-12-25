import MobileRigTools
import SwiftUI

/// Who holds which port on this Mac, and for which project.
struct PortsTab: View {
    @State private var all: [Listener]?
    @State private var stopping: Set<Listener.ID> = []
    @State private var showsOthers = false
    @Environment(Panel.self) private var panel

    var body: some View {
        Group {
            if let all {
                let tools = all.filter(\.isDevTool), others = all.filter { !$0.isDevTool }
                if tools.isEmpty {
                    PanelSign(title: "No dev tools running", line: "Metro, Gradle and others show here with their port and project.", symbol: "network", colour: .secondary)
                }
                VStack(spacing: 6) { ForEach(tools) { row($0) } }
                if !others.isEmpty {
                    Divider()
                    DisclosureGroup(isExpanded: $showsOthers) {
                        VStack(spacing: 6) { ForEach(others) { row($0) } }.padding(.top, 6)
                    } label: {
                        TabHeading("Other programs · \(others.count)")
                    }
                }
            } else {
                ProgressView("Looking for ports").controlSize(.small).frame(maxWidth: .infinity).padding(.vertical, 14)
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
                RowButton(symbol: "stop.fill", label: "Stop \(title(one))") { stop(one) }
            }
        }
        .lineLimit(1)
        .help(one.project?.path(percentEncoded: false) ?? "")
    }

    private func title(_ one: Listener) -> String {
        guard one.tool.hasFixedPort, let first = one.ports.first else { return one.tool.name }
        return "\(one.tool.name) · \(first)" + (one.ports.count > 1 ? " +\(one.ports.count - 1)" : "")
    }

    private func detail(_ one: Listener) -> String {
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
