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
    @State private var isAskingToRemove = false
    /// The settings files being asked about, and what to build once they are chosen.
    @State private var config: [String: Bool]?
    @State private var waitsForConfig: RigDevice.Platform?
    @Environment(Panel.self) private var panel
    @Environment(\.openWindow) private var openWindow

    private var builds: [RigBuilds.Build] { rig.builds.filter { $0.project == project } }
    private var shown: RigBuilds.Build? { builds.first { $0.id == chosen } ?? builds.first }

    private var isAway: Bool { rig.isAnswering == false }

    private func build(for platform: RigDevice.Platform) {
        chosen = nil
        Task {
            let choices = await rig.configChoices(for: project)
            guard rig.isDecided(choices, for: project) else { return (config, waitsForConfig) = (choices, platform) }
            (config, waitsForConfig) = (nil, nil)
            rig.buildProblem = await rig.build(project, for: platform)
        }
    }

    var body: some View {
        PanelPage(title: project, detail: "On \(rig.title)", back: { (panel.page, panel.tab) = (.home, .builds) }) {
            let platforms = rig.platforms(of: project)
            Group {
                if platforms.count > 1 {
                    Menu("Build") { ForEach(platforms, id: \.self) { platform in Button(platform.word) { build(for: platform) } } }.fixedSize()
                } else {
                    Button("Build") { build(for: platforms[0]) }
                }
            }
            .buttonBorderShape(.capsule).controlSize(.large)
            .disabled(builds.contains(where: \.isGoing) || rig.sending != nil || rig.removing == project || rig.isPaused || rig.isAnswering != true)
            .help(rig.folders[project] == nil ? "Build the copy \(rig.title) has" : "Send your latest changes to \(rig.title), then build them")
        } fixed: {
            cards
        } content: {
            if let shown {
                current(shown)
            } else {
                PanelSign(title: "Not built yet", line: "Its source is on \(rig.title). Build is above.", symbol: "shippingbox", colour: .secondary)
            }
            let others = builds.filter { $0.id != shown?.id }
            if !others.isEmpty {
                Divider()
                TabHeading("Other builds")
                VStack(spacing: 0) { ForEach(others) { row($0) } }
            }
        } foot: {
            if !rig.hasFolder(project) {
                Button("Link Folder…") {
                    guard let folder = AppPicker.projectFolder() else { return }
                    Task { rig.buildProblem = await rig.add(folder, as: project) }
                }
                .fixedSize()
                .disabled(rig.isPaused || isAway || rig.removing == project)
                .help("With the folder on this Mac, Build sends your latest changes first")
            }
            askAI
            Spacer(minLength: 0)
            MoreMenu(name: project) {
                Button("Settings Files…", systemImage: "doc.badge.gearshape") {
                    Task { (config, waitsForConfig) = (await rig.configChoices(for: project), nil) }
                }
                .disabled(!rig.hasFolder(project))
                Button("Clear Builds…", systemImage: "xmark.bin") { (isAskingToClear, isAskingToRemove) = (true, false) }
                    .disabled(!builds.contains { !$0.isGoing })
                Button("Remove Project…", systemImage: "trash", role: .destructive) { (isAskingToClear, isAskingToRemove) = (false, true) }
                    .disabled(builds.contains(where: \.isGoing) || rig.sending == project || rig.removing != nil || rig.isPaused)
            }
            .disabled(isAway)
        }
        .task { await rig.watchBuilds() }
        .task(id: shown?.id) {
            lines = []
            if let id = shown?.id { await rig.followLog(of: id) { lines = $0 } }
        }
    }

    @ViewBuilder private var cards: some View {
        if rig.isAnswering == false {
            Label(
                rig.isUnplugged ? "The cable is unplugged. A build goes on without it, and its result shows here once you are back." : "\(rig.title) is not answering. This keeps trying.",
                systemImage: rig.isUnplugged ? "cable.connector" : "moon.zzz"
            )
            .fixedSize(horizontal: false, vertical: true).font(.subheadline).foregroundStyle(.secondary)
        }
        if rig.isPaused { PausedNote(rig: rig) }
        if rig.sending == project { UnderWay("Sending your changes") }
        if rig.removing == project { UnderWay("Removing from \(rig.title)") }
        if let problem = rig.buildProblem { PanelCard(text: problem) { Button("OK") { rig.buildProblem = nil } } }
        if isAskingToClear {
            PanelCard(
                text: "Clear \(project)’s builds?\nThe finished builds, their output and the apps they made are deleted from \(rig.title). Waiting and running ones stay.",
                symbol: "trash"
            ) {
                Button("Clear", role: .destructive) {
                    (chosen, rig.buildNotes[project], isAskingToClear) = (nil, nil, false)
                    Task { rig.buildProblem = await rig.clearBuilds(of: project) }
                }
                Button("Cancel", role: .cancel) { isAskingToClear = false }
            }
        }
        if isAskingToRemove {
            PanelCard(
                text: "Remove \(project) from \(rig.title)?\nIts source there, what was installed beside it and its builds are deleted. This can’t be undone. The folder on your Mac stays.",
                symbol: "trash"
            ) {
                Button("Remove", role: .destructive) {
                    isAskingToRemove = false
                    Task {
                        rig.buildProblem = await rig.removeProject(project)
                        if rig.buildProblem == nil, panel.page == .project(project) { (panel.page, panel.tab) = (.home, .builds) }
                    }
                }
                Button("Cancel", role: .cancel) { isAskingToRemove = false }
            }
        }
        if let config { configCard(config) }
        if let note = rig.buildNotes[project] { Text(note).foregroundStyle(.secondary) }
        if let left = rig.sendNotes(for: project) { Text(left).foregroundStyle(.secondary) }
    }

    /// Before the first build that would take them, and from the … menu.
    @ViewBuilder private func configCard(_ choices: [String: Bool]) -> some View {
        let names = choices.keys.sorted()
        PanelCard(
            text: names.isEmpty
                ? "No settings files\nGit ignores none here, so a build gets all it needs."
                : "Send these settings files with each build?\nThey can hold passwords. \(rig.title) deletes them after the build and hides their values in its output.",
            symbol: "doc.badge.gearshape", colour: .secondary
        ) {
            if !names.isEmpty {
                Button(waitsForConfig == nil ? "Save" : "Build") {
                    rig.decide(choices, for: project)
                    let platform = waitsForConfig
                    (config, waitsForConfig) = (nil, nil)
                    if let platform { build(for: platform) }
                }
            }
            Button(names.isEmpty ? "OK" : "Cancel", role: .cancel) { (config, waitsForConfig) = (nil, nil) }
        } details: {
            ForEach(names, id: \.self) { name in
                Toggle(name, isOn: Binding { config?[name] ?? false } set: { config?[name] = $0 }).toggleStyle(.checkbox)
            }
        }
    }

    private var askAI: some View {
        Menu("Ask AI") {
            let folder = rig.folders[project].map { URL(filePath: $0) }
            Section("Run on your phone") { AskAI(prompt: rig.phones.runPrompt, folder: folder) }
            Section("Set up mobilerig.toml") { AskAI(prompt: AIPrompt.writeRecipe, folder: folder) }
        }
        .fixedSize()
        .help("Hand this project to your own AI agent")
    }

    /// The build whose output is shown, with what can be done with it.
    @ViewBuilder private func current(_ build: RigBuilds.Build) -> some View {
        BuildRow(title: "Build \(build.id) · \(build.target.word)", build: build, isAway: isAway) { BuildResult(build: build).font(.subheadline) }
        if build.status == .running, !isAway { WaitingBar() }
        HStack(spacing: 8) {
            if build.isGoing {
                Button("Stop") { Task { await rig.cancel(build) } }.accessibilityLabel("Stop build \(build.id)").disabled(isAway)
            } else if build.status == .passed, build.artifact != nil {
                InstallBuildMenu(rig: rig, build: build).disabled(isAway)
                if rig.savingBuild == build.id {
                    ProgressView().controlSize(.small)
                } else {
                    Button("Download") {
                        Task {
                            rig.buildNotes[project] = nil
                            rig.buildNotes[project] = await rig.saveToDownloads(build)
                        }
                    }
                    .fixedSize()
                    .disabled(isAway || rig.savingBuild != nil)
                    .help(build.target == .ios ? "Save the simulator app, zipped, to Downloads" : "Save the APK to Downloads")
                }
            } else if build.status == .failed {
                Menu("Ask AI to fix") {
                    AskAI(folder: rig.folders[project].map { URL(filePath: $0) }) {
                        AIPrompt.fixBuild(build.id, error: build.error, output: await rig.output(of: build.id))
                    }
                }
                .fixedSize()
                .accessibilityLabel("Ask AI to fix build \(build.id)")
            }
            Spacer(minLength: 0)
            Button("Open output") { openWindow.inFront("output", build.id) }
                .fixedSize()
                .help("Show all of it in a window of its own")
        }
        .buttonBorderShape(.capsule)
        BuildOutput(lines: lines)
            .frame(height: 200)
            .background(.black.opacity(0.25), in: .rect(cornerRadius: 10))
    }

    private func row(_ build: RigBuilds.Build) -> some View {
        Button { chosen = build.id } label: {
            BuildRow(title: "Build \(build.id) · \(build.target.word)", build: build, isAway: isAway) {
                BuildResult(build: build).font(.subheadline)
                Chevron(symbol: "chevron.up")
            }
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityHint("Shows its output")
    }
}

/// Puts a passed build on a running device: the rig's own, or an Android phone on this Mac's Wi-Fi.
struct InstallBuildMenu: View {
    let rig: RigModel
    let build: RigBuilds.Build

    var body: some View {
        let devices = rig.takers(of: build)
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
            .help(devices.isEmpty ? (build.target == .ios ? "Boot an iPhone or iPad simulator first" : "Boot an Android device or pair an Android phone first") : "Install on a running device and open it")
        }
    }
}
