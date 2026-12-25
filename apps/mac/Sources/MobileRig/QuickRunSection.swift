import MobileRigTools
import SwiftUI

/// Android without an emulator, above the devices, and the apps it ran last.
struct QuickRunSection: View {
    let quick: QuickRunModel
    let here: RigModel
    @State private var isTargeted = false
    @Environment(Panel.self) private var panel
    @Environment(\.openWindow) private var openWindow
    @Environment(\.dismissWindow) private var dismissWindow

    var body: some View {
        VStack(spacing: 6) {
            if let problem = quick.problem { PanelCard(text: problem) { Button("OK") { quick.problem = nil } } }
            first
            ForEach(quick.apps) { row($0) }
        }
        .background(.primary.opacity(isTargeted ? 0.1 : 0), in: .rect(cornerRadius: 10))
        .dropDestination(for: URL.self) { files, _ in
            guard quick.isReady, let file = files.first else { return false }
            start(file)
            return true
        } isTargeted: { isTargeted = $0 && quick.isReady }
        Divider()
    }

    @ViewBuilder private var first: some View {
        if quick.isDownloading {
            VStack(alignment: .leading, spacing: 6) {
                Text("Downloading droidsim, about a minute")
                WaitingBar()
            }
            .frame(minHeight: 40)
        } else {
            PanelRow(symbol: "smartphone", colour: quick.isReady ? .green : .secondary, title: "droidsim", detail: about) {
                switch quick.tools {
                case .ready: Button("Choose APK…") { if let file = AppPicker.apk() { start(file) } }
                case .toDownload: Button("Get") { Task { await quick.download() } }
                case .missing, nil: Link("Get", destination: URL(string: "https://developer.android.com/tools/agents/android-cli")!).buttonStyle(.bordered)
                }
            }
            .help("The app can use the network, but can't read your files. It has no Google Play services.")
        }
    }

    private var about: String {
        switch quick.tools {
        case .ready: "Android 17, no boot"
        case .toDownload: "Android without an emulator. About 280 MB from Google."
        case .missing, nil: "Android without an emulator. Needs Google’s Android CLI."
        }
    }

    private func row(_ app: QuickRunModel.App) -> some View {
        let run = quick.runs[app.id], isBad = run == nil && quick.endings[app.id] != nil
        return PanelRow(symbol: isBad ? "exclamationmark.triangle" : "macwindow", colour: isBad ? .orange : run == nil ? .secondary : .green, title: app.name, detail: detail(app, run)) {
            if let run {
                if here.shown.contains(app.avd) {
                    RowButton(symbol: "eye.slash", label: "Hide \(app.name)", help: "Hide its window. \(app.name) keeps running.") {
                        dismissWindow(id: "device", value: here.windowID(app.avd))
                    }
                } else {
                    RowButton(symbol: "eye", label: "Show \(app.name)") { show(app.avd) }
                }
                if run.isStopping { ProgressView().controlSize(.small) } else {
                    RowButton(symbol: "stop.fill", label: "Stop \(app.name)") { Task { await quick.stop(app.id) } }
                }
            } else {
                if quick.log(of: app.id) != nil { logs(app) }
                RowButton(symbol: "arrow.up.forward.app", label: "Run \(app.name)", help: "Run it again. A new build is picked up.") { start(app.file) }
                    .disabled(!quick.isReady)
            }
        }
        .contentShape(.rect)
        .help(app.file.path(percentEncoded: false))
        .contextMenu {
            if run != nil { Button("Bring to Front", systemImage: "macwindow") { show(app.avd) } }
            if run != nil { Button("Logs", systemImage: "text.alignleft") { openLogs(app) } }
            Button("Show in Finder", systemImage: "folder") { NSWorkspace.shared.activateFileViewerSelecting([app.file]) }
            Divider()
            Button("Erase Its Data and Run…", systemImage: "arrow.counterclockwise", role: .destructive) {
                Task {
                    guard await panel.ask("Erase what \(app.name) has saved in droidsim?\nIt starts as if new. This can’t be undone.", do: "Erase and Run") else { return }
                    start(app.file, erasing: true)
                }
            }
            .disabled(!quick.isReady)
            if run == nil { Button("Remove from List", systemImage: "xmark") { quick.forget(app.id) } }
        }
    }

    private func logs(_ app: QuickRunModel.App) -> some View {
        RowButton(symbol: "text.alignleft", label: "Logs of \(app.name)") {
            openLogs(app)
        }
    }

    private func openLogs(_ app: QuickRunModel.App) {
        openWindow(id: "quick-logs", value: app.id)
        NSApp.activate()
    }

    private func start(_ file: URL, erasing: Bool = false) {
        Task {
            await quick.run(file, erasing: erasing)
            if quick.runs[file.path] != nil { show(QuickRunModel.App(file: file).avd) }
        }
    }

    private func show(_ avd: String) {
        openWindow(id: "device", value: here.windowID(avd))
        NSApp.activate()
    }

    private func detail(_ app: QuickRunModel.App, _ run: QuickRunModel.Run?) -> String {
        if let run {
            if run.isStopping { return "Stopping" }
            guard run.isShown else { return "Starting" }
            return run.memory > 0 ? "Running · \(Int64(run.memory).formatted(.byteCount(style: .memory)))" : "Running"
        }
        switch quick.endings[app.id] {
        case .crashed: return "Crashed. Its logs say why."
        case .frozen: return "Stopped responding"
        case .killed: return "Ended unexpectedly"
        case .failed(let why): return why
        case .finished, nil: return app.file.lastPathComponent
        }
    }
}

/// The log of an app in droidsim.
struct QuickLogWindow: View {
    let id: QuickRunModel.App.ID
    let quick: QuickRunModel

    var body: some View {
        if let log = quick.log(of: id) {
            LogView(name: quick.app(id)?.name ?? "App", log: log) {
                EmptyState(title: "Waiting for logs", symbol: "text.alignleft", line: "Nothing logged yet.")
            }
        } else {
            EmptyState(title: "No logs", symbol: "text.alignleft", line: "Run the app again to see its logs.").frame(minWidth: 520, minHeight: 280)
        }
    }
}
