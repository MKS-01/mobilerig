import MobileRigSetup
import MobileRigStream
import SwiftUI

/// One project on the rig: build it, read the output, put the result on a device.
struct ProjectPage: View {
    let rig: RigModel
    let project: String
    /// The build whose output is shown; nil for the newest.
    @State private var chosen: Int?
    @State private var lines: [String] = []
    @State private var isAskingToClear = false
    @Environment(Panel.self) private var panel

    private var builds: [RigBuilds.Build] { rig.builds.filter { $0.project == project } }
    private var shown: RigBuilds.Build? { builds.first { $0.id == chosen } ?? builds.first }

    var body: some View {
        PanelPage(title: project, detail: "Project on \(rig.title)", isWide: true, back: { (panel.page, panel.tab) = (.home, .builds) }) {
            askAI
            Button("Build") {
                chosen = nil
                Task { rig.buildProblem = await rig.build(project) }
            }
            .buttonBorderShape(.capsule).controlSize(.large)
            .disabled(builds.contains(where: \.isGoing) || rig.sending != nil || rig.isPaused || rig.isAnswering != true)
            .help(rig.folders[project] == nil ? "Build the copy \(rig.title) has" : "Send your latest changes to \(rig.title), then build them")
        } fixed: {
            cards
        } content: {
            if builds.isEmpty {
                PanelSign(title: "Not built yet", line: "Its source is on \(rig.title). Build is above.", symbol: "shippingbox", colour: .secondary)
            }
            ForEach(builds) { build in
                row(build)
                if build.id != builds.last?.id { Divider() }
            }
        } foot: {
            VStack(alignment: .leading, spacing: 10) {
                if let shown { BuildOutput(title: "Output of build \(shown.id)", lines: lines) }
                HStack {
                    if !rig.hasFolder(project) {
                        Button("Choose Folder…") {
                            guard let folder = AppPicker.projectFolder() else { return }
                            Task { rig.buildProblem = await rig.add(folder, as: project) }
                        }
                        .disabled(rig.isPaused)
                        .help("With the folder on this Mac, Build sends your latest changes first")
                    }
                    Spacer()
                    Button("Clear…") { isAskingToClear = true }
                        .disabled(!builds.contains { !$0.isGoing })
                        .help("Delete the finished builds from \(rig.title)")
                }
            }
        }
        .task { await rig.watchBuilds() }
        .task(id: shown?.id) { await readLog() }
    }

    @ViewBuilder private var cards: some View {
        if rig.isAnswering == false {
            Label("\(rig.title) is not answering. This keeps trying.", systemImage: "moon.zzz").font(.subheadline).foregroundStyle(.secondary)
        }
        if rig.isPaused { PausedNote(rig: rig) }
        if rig.sending == project {
            HStack(spacing: 8) {
                ProgressView().controlSize(.small)
                Text("Sending your changes").foregroundStyle(.secondary)
            }
        }
        if let problem = rig.buildProblem { PanelCard(text: problem) { Button("OK") { rig.buildProblem = nil } } }
        if isAskingToClear {
            PanelCard(
                text: "Clear \(project)’s builds?\nThe finished builds, their output and their .apk files are deleted from \(rig.title). Waiting and running ones stay.",
                symbol: "trash"
            ) {
                Button("Clear", role: .destructive) {
                    (chosen, rig.buildNotes[project], isAskingToClear) = (nil, nil, false)
                    Task { rig.buildProblem = await rig.clearBuilds(of: project) }
                }
                Button("Cancel", role: .cancel) { isAskingToClear = false }
            }
        }
        if let note = rig.buildNotes[project] { Text(note).foregroundStyle(.secondary) }
        if let left = rig.leftOut[project] { Text(left).foregroundStyle(.secondary) }
    }

    private var askAI: some View {
        Menu("Ask AI") {
            let folder = rig.folders[project].map { URL(filePath: $0) }
            Section("Run on your phone") { AskAI(prompt: rig.phones.runPrompt, folder: folder) }
            Section("Set up mobilerig.toml") { AskAI(prompt: AIPrompt.writeRecipe, folder: folder) }
        }
        .fixedSize().buttonBorderShape(.capsule).controlSize(.large)
        .help("Hand this project to your own AI agent")
    }

    @ViewBuilder private func row(_ build: RigBuilds.Build) -> some View {
        BuildRow(title: "Build \(build.id)", build: build) {
            HStack(spacing: 10) {
                BuildResult(build: build).font(.subheadline)
                if build.isGoing {
                    Button("Stop") { Task { await rig.cancel(build) } }.accessibilityLabel("Stop build \(build.id)")
                } else if build.status == .passed, build.artifact != nil {
                    InstallBuildMenu(rig: rig, build: build)
                } else if build.status == .failed {
                    Menu("Ask AI to fix") {
                        AskAI(folder: rig.folders[project].map { URL(filePath: $0) }) {
                            AIPrompt.fixBuild(build.id, error: build.error, output: await rig.output(of: build.id))
                        }
                    }
                    .fixedSize()
                    .accessibilityLabel("Ask AI to fix build \(build.id)")
                }
                Button("Output") { chosen = build.id }
                    .disabled(shown?.id == build.id)
                    .accessibilityLabel("Output of build \(build.id)")
            }
            .buttonBorderShape(.capsule)
        }
        if build.status == .running { WaitingBar() }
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

    var body: some View {
        let devices = (rig.devices + rig.phones.devices).filter { $0.platform == .android && $0.state == .running }
        if rig.installingBuild == build.id {
            ProgressView().controlSize(.small)
        } else {
            Menu {
                ForEach(devices) { device in
                    Button(device.menuName) {
                        Task {
                            rig.buildNotes[build.project] = nil
                            rig.buildNotes[build.project] = await rig.install(build, on: device.avd)
                        }
                    }
                }
            } label: {
                Text("Install")
            }
            .fixedSize()
            .accessibilityLabel("Install build \(build.id)")
            .disabled(devices.isEmpty || rig.installingBuild != nil)
            .help(devices.isEmpty ? "Boot an Android device or pair an Android phone first" : "Install on a running device and open it")
        }
    }
}

private struct BuildOutput: View {
    let title: String
    let lines: [String]

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(title).fontWeight(.semibold).padding(.bottom, 8)
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 1) {
                    ForEach(lines.indices, id: \.self) { Text(lines[$0].isEmpty ? " " : lines[$0]) }
                }
                .font(.system(size: 11, design: .monospaced))
                .textSelection(.enabled)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(12)
            }
            .frame(height: 230)
            .background(.black.opacity(0.25), in: .rect(cornerRadius: 10))
            // Follows the end once there is more than fits.
            .defaultScrollAnchor(.bottom, for: .initialOffset)
            .defaultScrollAnchor(.bottom, for: .sizeChanges)
            .defaultScrollAnchor(.top, for: .alignment)
            .overlay { if lines.isEmpty { Text("No output yet").foregroundStyle(.secondary) } }
        }
    }
}
