import MobileRigSetup
import MobileRigStream
import SwiftUI

/// Everything on the rig in a normal window: its devices, projects and state, by the list at the side.
struct AllDevicesView: View {
    enum Page: Hashable {
        case devices(DeviceGroup)
        case project(String)
        case spare, settings

        var title: String {
            switch self {
            case .devices(let group): group.rawValue
            case .project(let name): name
            case .spare: "Spare Mac"
            case .settings: "Settings"
            }
        }
    }

    /// The spare Mac's page.
    private enum SpareTab: String, CaseIterable { case status = "Status", activity = "Activity log", macs = "Macs" }

    let rig: RigModel
    let thisRig: RigFirstRun
    @State private var spareTab = SpareTab.status
    @State var page: Page? = .devices(.all)
    @State private var problem: String?
    @State private var isAdding = false
    /// A folder chosen as a project that has no `mobilerig.toml` yet.
    @State private var recipeless: URL?
    @Environment(\.openWindow) private var openWindow

    private var needsRig: Bool {
        switch current {
        case .devices, .settings: false
        case .project, .spare: true
        }
    }

    /// Without a rig there are only this Mac's phones and Settings.
    private var current: Page {
        let page = page ?? .devices(.all)
        if rig.hasRig { return page }
        switch page {
        case .devices, .settings: return page
        case .project, .spare: return .devices(.all)
        }
    }

    var body: some View {
        NavigationSplitView {
            Sidebar(rig: rig, page: Binding(get: { current }, set: { page = $0 }))
        } detail: {
            Group {
                switch current {
                case .devices(let group): DevicesPage(rig: rig, group: group) { page = $0 }
                case .project(let name): ProjectPage(rig: rig, project: name, problem: $problem).id(name)
                case .spare: sparePage
                case .settings:
                    ScrollView { SettingsView(rig: rig, thisRig: thisRig, isRig: false).frame(maxWidth: .infinity) }
                }
            }
            // An empty page is only as wide as its scroll bar, and the message over it would be cut off.
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            // A devices page says it in a banner and keeps showing the phones.
            .overlay { if needsRig { RigTrouble(rig: rig) } }
        }
        .onChange(of: rig.askedForSettings, initial: true) {
            if rig.askedForSettings { (page, rig.askedForSettings) = (.settings, false) }
        }
        .onChange(of: rig.askedToAddProject, initial: true) {
            guard rig.askedToAddProject else { return }
            rig.askedToAddProject = false
            // After this update: the folder panel runs a loop of its own.
            Task { addProject() }
        }
        .navigationTitle(current.title)
        .navigationSubtitle(rig.hasRig ? [rig.title, rig.linkName].compactMap(\.self).joined(separator: " · ") : "This Mac")
        .toolbar {
            // The subtitle says how it is linked; this only speaks up when it isn't.
            if rig.hasRig, rig.isAnswering != true || rig.isPaused { ToolbarItem { RigState(rig: rig).labelStyle(.titleAndIcon).padding(.horizontal, 8) } }
            // The first send of a project has no page of its own yet.
            if let sending = rig.sending {
                ToolbarItem {
                    HStack(spacing: 6) {
                        ProgressView().controlSize(.small)
                        Text("Sending \(sending)")
                    }
                    .padding(.horizontal, 8)
                }
            }
            ToolbarItemGroup {
                if rig.hasRig {
                    Menu("Add a device", systemImage: "plus") {
                        Section("On the spare Mac") {
                            Button("New device…", systemImage: "macmini") { isAdding = true }
                                .disabled(rig.isAnswering != true || rig.isPaused)
                        }
                        Section("On this Mac") {
                            Button("Android phone, with a QR code", systemImage: "qrcode") { openWindow(id: "phone") }
                            if DeviceHub.app != nil { Button("iPhone, in Device Hub", systemImage: "iphone", action: DeviceHub.open) }
                        }
                    }
                    .menuIndicator(.hidden)
                    .help("Make a device on the spare Mac, or pair a phone with this one")
                } else if DeviceHub.app == nil {
                    Button("Pair an Android phone", systemImage: "qrcode") { openWindow(id: "phone") }
                        .help("Pair an Android phone with this Mac")
                } else {
                    Menu("Pair a phone", systemImage: "plus") {
                        Button("Android, with a QR code", systemImage: "qrcode") { openWindow(id: "phone") }
                        Button("iPhone, in Device Hub", systemImage: "iphone", action: DeviceHub.open)
                    }
                    .menuIndicator(.hidden)
                    .help("Pair a phone with this Mac")
                }
                Menu("Install an app", systemImage: "square.and.arrow.down") {
                    Section("Install an app file on") {
                        ForEach(takingApps) { device in Button(device.menuName) { install(on: device) } }
                    }
                }
                .menuIndicator(.hidden)
                .help("Install an app file on a running device")
                .disabled(takingApps.isEmpty)
                Menu("Ask AI", systemImage: "sparkles") {
                    Section("Run a project on your phone") { AskAI(prompt: rig.phones.runPrompt, folder: nil) }
                    if rig.hasRig {
                        Section("Set up a build on \(rig.title)") { AskAI(prompt: AIPrompt.writeRecipe, folder: nil) }
                    }
                }
                .menuIndicator(.hidden)
                .help("Hand a project to your own AI agent")
                if rig.hasRig {
                    Menu("Build", systemImage: "shippingbox") {
                        Section("Build on \(rig.title)") {
                            ForEach(rig.projects, id: \.self) { project in Button(project) { build(project) } }
                        }
                        Button("Add a Project…", systemImage: "folder.badge.plus") { addProject() }
                    }
                    .menuIndicator(.hidden)
                    .help("Build a project on the rig, or add one")
                    .disabled(rig.isAnswering != true || rig.sending != nil || rig.isPaused)
                }
            }
        }
        .sheet(isPresented: $isAdding) {
            NewDeviceSheet(place: "on the spare Mac", taken: rig.devices.map(\.name) + rig.additions.map(\.name)) { await rig.catalog() } create: { new in
                let why = await rig.add(new)
                // To where it can be seen coming.
                if why == nil { page = .devices(.all) }
                return why
            }
        }
        .alert("That did not work", isPresented: Binding(get: { problem != nil }, set: { if !$0 { problem = nil } })) {
        } message: {
            Text(problem ?? "")
        }
        .alert(
            "No mobilerig.toml in \(recipeless?.lastPathComponent ?? "that folder")",
            isPresented: Binding(get: { recipeless != nil }, set: { if !$0 { recipeless = nil } }), presenting: recipeless
        ) { folder in
            AskAI(prompt: AIPrompt.writeRecipe, folder: folder)
            Button("Cancel", role: .cancel) {}
        } message: { _ in
            Text("That file says how the spare Mac builds the project. Your AI agent can write it. Check the commands, then add the folder again.")
        }
        .frame(minWidth: 760, minHeight: 420)
        .onAppear {
            rig.showsPictures = true
            rig.agent.openWindow = { openWindow(id: "device", value: $0) }
        }
        .onDisappear { rig.showsPictures = false }
        .task { await rig.watch() }
        // For the counts at the side; the pages about them ask more often.
        .task { await rig.watchStatus(every: .seconds(10)) }
        .task { await rig.watchBuilds(every: .seconds(10)) }
    }

    private var sparePage: some View {
        VStack(spacing: 0) {
            Picker("Show", selection: $spareTab) { ForEach(SpareTab.allCases, id: \.self) { Text($0.rawValue).tag($0) } }
                .pickerStyle(.segmented)
                .labelsHidden()
                .fixedSize()
                .padding(.top, 14)
            switch spareTab {
            case .status:
                InfoPage {
                    RigTab(rig: rig, showsMacs: false)
                    Divider()
                    HStack {
                        Text("Start again from the first page, on this Mac.").foregroundStyle(.secondary)
                        Spacer()
                        ResetButton(isRig: false)
                    }
                }
            case .activity: ActivityPage(rig: rig)
            case .macs: InfoPage { ForEach(rig.status?.peers ?? [], id: \.name) { MacRow(name: rig.title(of: $0), isThis: $0.name == rig.callsign) } }
            }
        }
    }

    /// Everything an app file can be put on now.
    private var takingApps: [RigDevice] { rig.listed.filter { $0.state == .running } }

    private func install(on device: RigDevice) {
        guard let file = AppPicker.file(for: device) else { return }
        page = .devices(.all)
        Task {
            let outcome = await rig.install([file], on: device.avd)
            rig.say(outcome.ok ? "\(outcome.text) on \(device.name)" : outcome.text, about: device.avd, isGood: outcome.ok)
        }
    }

    private func addProject() {
        guard let folder = AppPicker.projectFolder() else { return }
        guard FileManager.default.fileExists(atPath: folder.appending(path: "mobilerig.toml").path) else { return recipeless = folder }
        Task {
            problem = await rig.add(folder)
            if problem == nil, let added = try? Project(folder: folder).name { page = .project(added) }
        }
    }

    private func build(_ project: String) {
        page = .project(project)
        Task { problem = await rig.build(project) }
    }
}

private struct Sidebar: View {
    let rig: RigModel
    @Binding var page: AllDevicesView.Page?
    @Environment(\.openWindow) private var openWindow
    @Environment(\.sidebarRowSize) private var rowSize
    /// A press on the empty part of a list clears its highlight while the page stays: the lists are made again.
    @State private var cleared = 0

    /// The two rows at the foot, by the icon size set in System Settings.
    private var footHeight: CGFloat { (rowSize == .large ? 100 : 84) - (rig.hasRig ? 0 : 32) }

    var body: some View {
        let selection = Binding(get: { page }, set: { if let new = $0 { page = new } else { cleared += 1 } })
        // The foot is under the list, not over it: a safeAreaInset draws nothing behind, and rows showed through.
        VStack(spacing: 0) {
            List(selection: selection) {
                ForEach(DeviceGroup.allCases) { group in
                    item(group.rawValue, group.symbol, group.colour, .devices(group), count: rig.listed.count(where: group.holds))
                }
                if rig.hasRig, !rig.projects.isEmpty {
                    Section("Projects") {
                        ForEach(rig.projects, id: \.self) { item($0, "shippingbox", .green, .project($0)) }
                    }
                }
            }
            .listStyle(.sidebar)
            .id(cleared)
            foot(selection)
        }
        .navigationSplitViewColumnWidth(min: 190, ideal: 220, max: 300)
    }

    private func foot(_ selection: Binding<AllDevicesView.Page?>) -> some View {
        VStack(spacing: 10) {
            if let capacity = rig.activity?.capacity { RoomMeter(capacity: capacity).padding(.horizontal, 16) }
            // The spare Mac and Settings, as a short list of their own. Arrow keys do not cross into it; Tab does.
            List(selection: selection) {
                if rig.hasRig { SpareRow(rig: rig).tag(AllDevicesView.Page.spare) }
                item("Settings", "gearshape", .secondary, .settings)
            }
            .listStyle(.sidebar)
            .scrollDisabled(true)
            .scrollContentBackground(.hidden)
            .frame(height: footHeight)
            .id(cleared)
            if !rig.hasRig {
                Button("Set up a spare Mac…") { openWindow(id: "setup") }.buttonBorderShape(.capsule)
            }
            Text(AppVersion.short).font(.caption).foregroundStyle(.secondary).monospacedDigit().help(AppVersion.shown)
        }
        .padding(.bottom, 14)
    }

    private func item(_ name: String, _ symbol: String, _ colour: Color, _ page: AllDevicesView.Page, count: Int = 0) -> some View {
        // The tag goes last: a badge outside it hides it from the list, and the row can't be selected.
        Label { Text(name) } icon: { SidebarIcon(symbol: symbol, colour: colour) }.badge(count).tag(page)
    }
}

/// The spare Mac, and whether it answers: a shape as well as a colour.
private struct SpareRow: View {
    let rig: RigModel
    @Environment(\.backgroundProminence) private var prominence

    private var state: (symbol: String, colour: Color, words: String)? {
        if rig.isReachingSpare { nil }
        else if rig.problem != nil { ("exclamationmark.triangle.fill", .orange, "Can’t connect") }
        else if rig.isSpareAway { ("moon.zzz.fill", .orange, "Not answering") }
        else if rig.isPaused { ("pause.circle.fill", .orange, "Paused") }
        else { ("checkmark.circle.fill", .green, "Answering") }
    }

    var body: some View {
        HStack {
            Label { Text("Spare Mac") } icon: { SidebarIcon(symbol: "macmini", colour: .blue) }
            Spacer()
            if let state {
                Image(systemName: state.symbol)
                    .symbolRenderingMode(.monochrome)
                    .font(.caption)
                    .foregroundStyle(prominence == .increased ? .white : state.colour)
                    .exactColour()
                    .help(state.words)
                    .accessibilityLabel(state.words)
            }
        }
    }
}

private struct SidebarIcon: View {
    let symbol: String
    let colour: Color
    @Environment(\.backgroundProminence) private var prominence
    private var wide: Bool { symbol == "macmini" || symbol == "laptopcomputer" }

    var body: some View {
        // The selected row of the active window is filled with blue: white there, as in Apple's own sidebars.
        Image(systemName: symbol)
            .symbolRenderingMode(.monochrome)
            // Smaller than a sidebar's own, and every one in the same width: the Macs are much wider than the phones.
            .font(.system(size: wide ? 9.5 : 11))
            .frame(width: 16)
            .foregroundStyle(prominence == .increased ? .white : colour)
            .exactColour()
    }
}

/// Why there is nothing to show from the rig.
private struct RigTrouble: View {
    let rig: RigModel
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        if rig.isReachingSpare {
            ProgressView("Reaching \(rig.title)")
        } else if rig.isSpareAway {
            let trouble = rig.spareTrouble
            EmptyState(title: trouble.title, symbol: trouble.symbol, line: trouble.line) {
                if !rig.needsUpdate { Button("Set up…") { openWindow(id: "setup") } }
            }
            .background(.background)
        }
    }
}

/// A page of facts: no wider than reads well.
struct InfoPage<Content: View>: View {
    @ViewBuilder let content: Content

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) { content }
                .frame(maxWidth: 560)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 24)
                .padding(.vertical, 20)
        }
    }
}

/// Who did what on the rig, newest first.
private struct ActivityPage: View {
    let rig: RigModel

    var body: some View {
        let all = rig.status?.activity ?? []
        let events = all.filter { ($0.time?.timeIntervalSince1970 ?? .infinity) > rig.activityClearedUpTo }
        ScrollView {
            VStack(spacing: 0) {
                if !all.isEmpty {
                    HStack {
                        if events.count < all.count {
                            Text("Older entries are hidden on this Mac. \(rig.title) keeps its log.").foregroundStyle(.secondary)
                            Button("Show all") { rig.activityClearedUpTo = 0 }.buttonBorderShape(.capsule)
                        }
                        Spacer()
                        Button("Clear") { rig.activityClearedUpTo = all.compactMap { $0.time?.timeIntervalSince1970 }.max() ?? 0 }
                            .buttonBorderShape(.capsule)
                            .disabled(events.isEmpty)
                            .help("Hide these entries on this Mac")
                    }
                    .padding(.bottom, 8)
                }
                ForEach(events.indices, id: \.self) { index in
                    if index > 0 { Divider() }
                    row(events[index])
                }
            }
            .padding(.horizontal, 24)
            .padding(.vertical, 12)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .overlay {
            if rig.status != nil, events.isEmpty {
                EmptyState(title: "Nothing has happened yet", symbol: "clock", line: "Boots, installs and builds are listed here.")
            }
        }
        .task { await rig.watchStatus() }
    }

    private func row(_ event: RigStatus.Event) -> some View {
        HStack(spacing: 14) {
            Image(systemName: event.ok ? "checkmark" : "xmark").foregroundStyle(event.ok ? .green : .red).frame(width: 22)
                .accessibilityLabel(event.ok ? "Done" : "Failed")
            Text(Self.words[event.action] ?? event.action).frame(width: 130, alignment: .leading)
            Text(target(of: event)).foregroundStyle(.secondary).truncationMode(.middle)
            Spacer(minLength: 8)
            Text(event.by.map(rig.title(of:)) ?? "").foregroundStyle(.secondary)
            Text(event.time.map(when) ?? "").foregroundStyle(.secondary).monospacedDigit().frame(width: 130, alignment: .trailing)
        }
        .lineLimit(1)
        .frame(minHeight: 34)
        .accessibilityElement(children: .combine)
    }

    /// By the device's name, not its id.
    private func target(of event: RigStatus.Event) -> String {
        if event.action == "posture", event.target == "half" { return "half open" }
        guard let device = rig.devices.filter({ event.target.contains($0.avd) }).max(by: { $0.avd.count < $1.avd.count })
        else { return event.target }
        return event.target.replacing(device.avd, with: device.name)
    }

    private func when(_ time: Date) -> String {
        let today = Calendar.current.isDateInToday(time)
        return time.formatted(today ? .dateTime.hour().minute() : .dateTime.day().month(.abbreviated).hour().minute())
    }

    private static let words = [
        "device.create": "Create device", "device.delete": "Delete device",
        "device.boot": "Boot", "device.stop": "Stop", "install": "Install app", "app.launch": "Open app",
        "app.stop": "Stop app", "app.clear": "Clear app data", "app.uninstall": "Uninstall app", "openUrl": "Open link",
        "rotate": "Rotate", "posture": "Fold", "build.start": "Build",
        "build.end": "Build ended", "build.cancel": "Stop build", "build.install": "Install build",
        "build.download": "Copy build", "build.clear": "Clear builds",
        "pair": "Pair a Mac", "unpair": "Remove a Mac", "rig.pause": "Pause the rig", "rig.resume": "Resume the rig",
    ]
}
