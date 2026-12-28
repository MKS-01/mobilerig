import MobileRigTools
import SwiftUI

/// Android without an emulator: an app is chosen here, or dropped.
struct DroidsimRow: View {
    let quick: QuickRunModel
    let here: RigModel
    @Environment(\.openWindow) private var openWindow

    var body: some View { row.modifier(TakesAPK(isReady: quick.isReady, start: start)) }

    private func start(_ file: URL) { Task { await quick.open(file, on: here, openWindow) } }

    @ViewBuilder private var row: some View {
        if quick.isDownloading {
            VStack(alignment: .leading, spacing: 6) {
                Text("Downloading droidsim, about a minute")
                WaitingBar()
            }
            .frame(minHeight: 40)
        } else {
            PanelRow(symbol: "smartphone", title: "droidsim", detail: about) {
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
        case .ready: "Runs one Android 17 app"
        case .toDownload: "Android without an emulator. About 280 MB from Google."
        case .missing, nil: "Android without an emulator. Needs Google’s Android CLI."
        }
    }
}

/// An app droidsim ran, with what can be done to it now.
struct DroidsimAppRow: View {
    let app: QuickRunModel.App
    let quick: QuickRunModel
    let here: RigModel
    @Environment(Panel.self) private var panel
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        let run = quick.runs[app.id], isBad = run == nil && quick.endings[app.id] != nil
        return PanelRow(symbol: isBad ? "exclamationmark.triangle" : "macwindow", colour: isBad ? .orange : run == nil ? .secondary : .green, title: app.name, detail: detail(run)) {
            HStack(spacing: 6) {
                if let run {
                    WindowButton(rig: here, avd: app.avd, name: app.name)
                    if run.isStopping { ProgressView().controlSize(.small) } else {
                        RowButton(symbol: "stop.fill", label: "Stop \(app.name)") { Task { await quick.stop(app.id) } }
                    }
                } else {
                    if quick.log(of: app.id) != nil { RowButton(symbol: "text.alignleft", label: "Logs of \(app.name)") { openLogs() } }
                    RowButton(symbol: "arrow.up.forward.app", label: "Run \(app.name)", help: "Run it again. A new build is picked up.") { start() }
                        .disabled(!quick.isReady)
                }
            }
        }
        .contentShape(.rect)
        .modifier(TakesAPK(isReady: quick.isReady) { file in Task { await quick.open(file, on: here, openWindow) } })
        .help(app.file.path(percentEncoded: false))
        .contextMenu {
            if run != nil { Button("Bring to Front", systemImage: "macwindow") { show() } }
            if run != nil { Button("Logs", systemImage: "text.alignleft") { openLogs() } }
            Button("Show in Finder", systemImage: "folder") { NSWorkspace.shared.activateFileViewerSelecting([app.file]) }
            Divider()
            Button("Erase Its Data and Run…", systemImage: "arrow.counterclockwise", role: .destructive) {
                Task {
                    guard await panel.ask("Erase what \(app.name) has saved in droidsim?\nIt starts as if new. This can’t be undone.", do: "Erase and Run") else { return }
                    start(erasing: true)
                }
            }
            .disabled(!quick.isReady)
            if run == nil { Button("Remove from List", systemImage: "xmark") { quick.forget(app.id) } }
        }
    }

    private func openLogs() { openWindow.inFront("quick-logs", app.id) }

    private func start(erasing: Bool = false) { Task { await quick.open(app.file, erasing: erasing, on: here, openWindow) } }

    private func show() { openWindow.inFront("device", here.windowID(app.avd)) }

    private func detail(_ run: QuickRunModel.Run?) -> String {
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

/// An APK dropped on any of droidsim's rows runs.
private struct TakesAPK: ViewModifier {
    let isReady: Bool
    let start: (URL) -> Void
    @State private var isTargeted = false

    func body(content: Content) -> some View {
        content
            .background(.primary.opacity(isTargeted ? 0.1 : 0), in: .rect(cornerRadius: 10))
            .dropDestination(for: URL.self) { files, _ in
                guard isReady, let file = files.first else { return false }
                start(file)
                return true
            } isTargeted: { isTargeted = $0 && isReady }
    }
}

extension QuickRunModel {
    /// Runs it, and shows its window once it has one.
    fileprivate func open(_ file: URL, erasing: Bool = false, on here: RigModel, _ openWindow: OpenWindowAction) async {
        await run(file, erasing: erasing)
        if runs[file.path] != nil { openWindow.inFront("device", here.windowID(App(file: file).avd)) }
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
