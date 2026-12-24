import MobileRigSetup
import MobileRigStream
import SwiftUI

/// One project on the rig: build it, read the output, put the result on a device.
struct ProjectPage: View {
    let rig: RigModel
    let project: String
    /// Why a build did not start.
    @Binding var problem: String?
    /// The build whose output is shown; nil for the newest.
    @State private var chosen: Int?
    @State private var lines: [String] = []
    @State private var note: String?
    @State private var isAskingToClear = false

    private var builds: [RigBuilds.Build] { rig.builds.filter { $0.project == project } }
    private var shown: RigBuilds.Build? { builds.first { $0.id == chosen } ?? builds.first }

    var body: some View {
        VStack(spacing: 0) {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    HStack {
                        TabHeading("Builds").accessibilityAddTraits(.isHeader)
                        Spacer()
                        if rig.sending == project {
                            ProgressView().controlSize(.small)
                            Text("Sending your changes").foregroundStyle(.secondary)
                        } else if !rig.hasFolder(project) {
                            Button("Choose Folder…") {
                                guard let folder = AppPicker.projectFolder() else { return }
                                Task { problem = await rig.add(folder, as: project) }
                            }
                            .buttonBorderShape(.capsule)
                            .disabled(rig.isPaused)
                            .help("With the folder on this Mac, Build sends your latest changes first")
                        }
                        Menu("Ask AI", systemImage: "sparkles") {
                            let folder = rig.folders[project].map { URL(filePath: $0) }
                            if let shown, shown.status == .failed {
                                Section("Fix build \(shown.id)") {
                                    AskAI(prompt: AIPrompt.fixBuild(shown.id, error: shown.error, output: lines), folder: folder)
                                }
                            }
                            Section("Run on your phone") { AskAI(prompt: rig.phones.runPrompt, folder: folder) }
                            Section("Set up mobilerig.toml") { AskAI(prompt: AIPrompt.writeRecipe, folder: folder) }
                        }
                        .fixedSize()
                        .buttonBorderShape(.capsule)
                        .help("Hand this project to your own AI agent")
                        Button("Clear…") { isAskingToClear = true }
                            .buttonBorderShape(.capsule)
                            .disabled(!builds.contains { !$0.isGoing })
                            .help("Delete the finished builds from \(rig.title)")
                        Button("Build") {
                            chosen = nil
                            Task { problem = await rig.build(project) }
                        }
                        .buttonBorderShape(.capsule)
                        .disabled(builds.contains(where: \.isGoing) || rig.sending != nil || rig.isPaused)
                        .help(rig.folders[project] == nil ? "Build the copy \(rig.title) has" : "Send your latest changes to \(rig.title), then build them")
                    }
                    if rig.isPaused { PausedNote(rig: rig) }
                    if let note { Text(note).foregroundStyle(.secondary) }
                    if let left = rig.leftOut[project] { Text(left).foregroundStyle(.secondary) }
                    VStack(spacing: 0) {
                        ForEach(builds) { build in
                            Divider()
                            row(build)
                        }
                    }
                }
                .padding(.horizontal, 24)
                .padding(.vertical, 20)
            }
            .overlay {
                if builds.isEmpty {
                    EmptyState(title: "Not built yet", symbol: "shippingbox", line: "Its source is on \(rig.title). Build is above.")
                }
            }
            if let shown {
                Divider()
                BuildOutput(title: "Output of build \(shown.id)", lines: lines).frame(minHeight: 160, idealHeight: 280, maxHeight: 320)
            }
        }
        .confirmationDialog("Clear \(project)'s builds?", isPresented: $isAskingToClear) {
            Button("Clear", role: .destructive) {
                (chosen, note) = (nil, nil)
                Task { problem = await rig.clearBuilds(of: project) }
            }
        } message: {
            Text("The finished builds, their output and their .apk files are deleted from \(rig.title). Waiting and running ones stay.")
        }
        .task { await rig.watchBuilds() }
        .task(id: shown?.id) { await readLog() }
    }

    @ViewBuilder private func row(_ build: RigBuilds.Build) -> some View {
        BuildRow(build: build, title: "Build \(build.id)") {
            HStack(spacing: 10) {
                BuildResult(build: build).font(.subheadline)
                if build.isGoing {
                    Button("Stop") { Task { await rig.cancel(build) } }.accessibilityLabel("Stop build \(build.id)")
                } else if build.status == .passed, build.artifact != nil {
                    InstallBuildMenu(rig: rig, build: build, note: $note)
                }
                Button("Output") { chosen = build.id }
                    .disabled(shown?.id == build.id)
                    .accessibilityLabel("Output of build \(build.id)")
            }
            .buttonBorderShape(.capsule)
        }
        .padding(.vertical, 2)
        if build.status == .running { WaitingBar().padding(.leading, 36).padding(.bottom, 10) }
    }

    /// All of it so far, then the new lines while the build goes on.
    private func readLog() async {
        lines = []
        guard let id = shown?.id else { return }
        var next = 0
        while !Task.isCancelled {
            guard let more = await rig.log(of: id, from: next) else {
                try? await Task.sleep(for: .seconds(2))
                continue
            }
            guard !Task.isCancelled else { return }
            if !more.lines.isEmpty { lines = (lines + more.lines).suffix(4000) }
            let isAtEnd = more.next == next || more.lines.isEmpty
            next = more.next
            if isAtEnd {
                guard more.build.isGoing else { return }
                try? await Task.sleep(for: .seconds(1))
            }
        }
    }
}

/// Puts a passed build on a running Android device: the rig's own, or an Android phone on this Mac's Wi-Fi.
struct InstallBuildMenu: View {
    let rig: RigModel
    let build: RigBuilds.Build
    /// Where what came of it is said.
    @Binding var note: String?
    /// The symbol alone, where the panel has no room for the word.
    var isCompact = false

    var body: some View {
        let devices = (rig.devices + rig.phones.devices).filter { $0.platform == .android && $0.state == .running }
        if rig.installingBuild == build.id {
            ProgressView().controlSize(.small)
        } else {
            Menu {
                ForEach(devices) { device in
                    Button(device.menuName) {
                        Task {
                            note = nil
                            note = await rig.install(build, on: device.avd)
                        }
                    }
                }
            } label: {
                if isCompact { Image(systemName: "square.and.arrow.down") } else { Text("Install") }
            }
            .menuIndicator(isCompact ? .hidden : .automatic)
            .fixedSize()
            .accessibilityLabel("Install build \(build.id)")
            .disabled(devices.isEmpty || rig.installingBuild != nil)
            .task { await rig.phones.watch() }
            .help(devices.isEmpty ? "Boot an Android device or pair an Android phone first" : "Install on a running device and open it")
        }
    }
}

private struct BuildOutput: View {
    let title: String
    let lines: [String]

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            TabHeading(title).padding(.horizontal, 24).padding(.vertical, 8)
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 1) {
                    ForEach(lines.indices, id: \.self) { Text(lines[$0].isEmpty ? " " : lines[$0]) }
                }
                .font(.system(size: 11, design: .monospaced))
                .textSelection(.enabled)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 24)
                .padding(.bottom, 12)
            }
            // Follows the end once there is more than fits.
            .defaultScrollAnchor(.bottom, for: .initialOffset)
            .defaultScrollAnchor(.bottom, for: .sizeChanges)
            .defaultScrollAnchor(.top, for: .alignment)
            .overlay { if lines.isEmpty { Text("No output yet").foregroundStyle(.secondary) } }
        }
    }
}
