import AppKit
import MobileRigStream
import SwiftUI

/// One build's whole output, with room for Gradle's long lines. It stays open when the panel closes.
struct OutputWindow: View {
    let id: Int
    let rig: RigModel
    @State private var lines: [String] = []

    private var build: RigBuilds.Build? { rig.builds.first { $0.id == id } }

    private var status: String {
        switch build?.status {
        case .queued where rig.isAnswering == false, .running where rig.isAnswering == false: rig.isUnplugged ? "Was building · cable unplugged" : "Was building · \(rig.title) is not answering"
        case .queued: "Waiting"
        case .running: "Building"
        case .passed: "Passed"
        case .failed: "Failed"
        case .canceled: "Stopped"
        case nil: ""
        }
    }

    var body: some View {
        BuildOutput(lines: lines)
            .frame(minWidth: 520, minHeight: 280)
            .navigationTitle(build.map { "\($0.project) Build \(id)" } ?? "Build \(id)")
            .navigationSubtitle(status)
            .toolbar {
                Button("Copy all", systemImage: "document.on.document") {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(lines.joined(separator: "\n"), forType: .string)
                }
                .help("Copy all the lines shown here")
                .disabled(lines.isEmpty)
            }
            .task { await rig.watchBuilds() }
            .task { await rig.followLog(of: id) { lines = $0 } }
    }
}

/// A build's lines, in the panel and in the window.
struct BuildOutput: View {
    let lines: [String]
    @State private var position = ScrollPosition(edge: .bottom)
    @State private var follows = true

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 1) {
                ForEach(lines.indices, id: \.self) { Text(lines[$0].isEmpty ? " " : lines[$0]) }
            }
            .font(.system(size: 11, design: .monospaced))
            .textSelection(.enabled)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(10)
        }
        .scrollPosition($position)
        // Wrapped lines get their height late, which would leave the last one cut.
        .defaultScrollAnchor(follows ? .bottom : .top, for: .sizeChanges)
        // Follows the newest line until the person scrolls up, and again once they are back at the end.
        .onChange(of: lines.count, initial: true) { if follows { position.scrollTo(edge: .bottom) } }
        .onScrollPhaseChange { old, new, context in
            guard new == .idle, old != .animating else { return }
            let seen = context.geometry
            follows = seen.visibleRect.maxY >= seen.contentSize.height - 20
        }
        .overlay { if lines.isEmpty { Text("No output yet").foregroundStyle(.secondary) } }
    }
}
