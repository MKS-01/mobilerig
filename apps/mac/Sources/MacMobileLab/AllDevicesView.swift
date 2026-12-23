import LabSetup
import LabStream
import SwiftUI

/// Everything on the rig in a normal window: its devices, projects and state, by the list at the side.
struct AllDevicesView: View {
    enum Page: Hashable {
        case devices(DeviceGroup)
        case project(String)
        case status, activity, macs, phones, settings

        var title: String {
            switch self {
            case .devices(.all): "All devices"
            case .devices(let group): group.rawValue
            case .project(let name): name
            case .status: "Status"
            case .activity: "Activity log"
            case .macs: "Macs"
            case .phones: "Phones"
            case .settings: "Settings"
            }
        }
    }

    let rig: RigModel
    let thisRig: RigFirstRun
    @State var page: Page? = .devices(.all)
    @State private var problem: String?
    /// A folder chosen as a project that has no `mml.toml` yet.
    @State private var recipeless: URL?
    @Environment(\.openWindow) private var openWindow

    /// Without a rig there are only the phones and Settings.
    private var current: Page { rig.hasRig ? page ?? .devices(.all) : page == .settings ? .settings : .phones }

    var body: some View {
        NavigationSplitView {
            Sidebar(rig: rig, page: Binding(get: { current }, set: { page = $0 }))
        } detail: {
            Group {
                switch current {
                case .devices(let group): DevicesPage(rig: rig, group: group)
                case .project(let name): ProjectPage(rig: rig, project: name, problem: $problem).id(name)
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
                case .phones:
                    InfoPage {
                        if let message = rig.message { MessageCard(rig: rig, message: message) }
                        PhoneList(rig: rig)
                    }
                case .settings:
                    ScrollView { SettingsView(rig: rig, thisRig: thisRig, isRig: false).frame(maxWidth: .infinity) }
                case .macs: InfoPage { ForEach(rig.status?.peers ?? [], id: \.name) { MacRow(name: rig.title(of: $0), isThis: $0.name == rig.callsign) } }
                }
            }
            // An empty page is only as wide as its scroll bar, and the message over it would be cut off.
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .overlay { if current != .phones, current != .settings { RigTrouble(rig: rig) } }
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
            // Words, not a button: no glass behind them.
            ToolbarItem {
                Text(AppVersion.short).font(.caption).foregroundStyle(.secondary).monospacedDigit().padding(.horizontal, 8).help(AppVersion.shown)
            }
            .sharedBackgroundVisibility(.hidden)
            ToolbarItemGroup {
                if DeviceHub.app == nil {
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
        .alert("That did not work", isPresented: Binding(get: { problem != nil }, set: { if !$0 { problem = nil } })) {
        } message: {
            Text(problem ?? "")
        }
        .alert(
            "No mml.toml in \(recipeless?.lastPathComponent ?? "that folder")",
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

    /// Everything an app file can be put on now.
    private var takingApps: [RigDevice] { (rig.running + rig.phones.devices).filter { $0.state == .running } }

    private func install(on device: RigDevice) {
        guard let file = AppPicker.file(for: device) else { return }
        page = device.isOnThisMac ? .phones : .devices(.all)
        Task {
            let outcome = await rig.install([file], on: device.avd)
            rig.say(outcome.ok ? "\(outcome.text) on \(device.name)" : outcome.text, about: device.avd, isGood: outcome.ok)
        }
    }

    private func addProject() {
        guard let folder = AppPicker.projectFolder() else { return }
        guard FileManager.default.fileExists(atPath: folder.appending(path: "mml.toml").path) else { return recipeless = folder }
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

enum DeviceGroup: String, CaseIterable, Identifiable {
    case all = "All", running = "Running", android = "Android", iPhone, iPad
    var id: Self { self }

    var symbol: String {
        switch self {
        case .all: "square.grid.2x2"
        case .running: "power"
        case .android: "smartphone"
        case .iPhone: "iphone"
        case .iPad: "ipad"
        }
    }

    /// What to say when it holds none.
    var nothing: String {
        switch self {
        case .all: "No devices"
        case .running: "Nothing is running"
        case .android: "No Android devices"
        case .iPhone: "No iPhones"
        case .iPad: "No iPads"
        }
    }

    var colour: Color {
        switch self {
        case .running, .android: .green
        case .all, .iPhone, .iPad: .blue
        }
    }

    func holds(_ device: RigDevice) -> Bool {
        switch self {
        case .all: true
        case .running: device.state != .off
        case .android: device.platform == .android
        case .iPhone: device.platform == .ios && !device.name.contains("iPad")
        case .iPad: device.name.contains("iPad")
        }
    }
}

private struct Sidebar: View {
    let rig: RigModel
    @Binding var page: AllDevicesView.Page?
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        List(selection: $page) {
            if rig.hasRig { rigDevices }
            Section(rig.hasRig ? "This Mac" : "Devices") {
                item("Phones", "iphone.gen3", .blue, .phones, count: rig.phones.connected)
            }
            if rig.hasRig { rigPages }
            Section("App") { item("Settings", "gearshape", .secondary, .settings) }
        }
        .navigationSplitViewColumnWidth(min: 190, ideal: 220, max: 300)
        .safeAreaBar(edge: .bottom) {
            VStack(spacing: 12) {
                if let capacity = rig.activity?.capacity { RoomMeter(capacity: capacity) }
                if !rig.hasRig {
                    Button("Set up a spare Mac…") { openWindow(id: "setup") }.buttonBorderShape(.capsule)
                }
                Text(AppVersion.short).font(.caption).foregroundStyle(.secondary).monospacedDigit().help(AppVersion.shown)
            }
            .padding(16)
        }
    }

    @ViewBuilder private var rigDevices: some View {
        Section("Devices") {
            ForEach(DeviceGroup.allCases) { group in
                item(group.rawValue, group.symbol, group.colour, .devices(group), count: rig.devices.count(where: group.holds))
            }
        }
    }

    @ViewBuilder private var rigPages: some View {
        if !rig.projects.isEmpty {
            Section("Projects") {
                ForEach(rig.projects, id: \.self) { item($0, "shippingbox", .green, .project($0)) }
            }
        }
        Section("Rig") {
            item("Status", "macmini", .blue, .status)
            item("Activity log", "clock", .orange, .activity)
            item("Macs", "laptopcomputer", .secondary, .macs, count: rig.status?.peers.count ?? 0)
        }
    }

    private func item(_ name: String, _ symbol: String, _ colour: Color, _ page: AllDevicesView.Page, count: Int = 0) -> some View {
        // The tag goes last: a badge outside it hides it from the list, and the row can't be selected.
        Label { Text(name) } icon: { SidebarIcon(symbol: symbol, colour: colour) }.badge(count).tag(page)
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
        if let problem = rig.problem {
            ContentUnavailableView {
                // It did answer when it is only out of date.
                Label(
                    rig.needsUpdate ? "Update needed" : "Can't connect to \(rig.title)",
                    systemImage: rig.needsUpdate ? "exclamationmark.triangle" : "network.slash")
            } description: {
                Text(problem)
            } actions: {
                if !rig.needsUpdate {
                    Button("Set up…") { openWindow(id: "setup") }.buttonBorderShape(.capsule).controlSize(.large)
                }
            }
            .background(.background)
        } else if rig.isAnswering == false {
            ContentUnavailableView {
                Label("\(rig.title) is not answering", systemImage: "network.slash")
            } description: {
                Text("Check that it is awake and connected. This window keeps trying.")
            } actions: {
                Button("Set up…") { openWindow(id: "setup") }.buttonBorderShape(.capsule).controlSize(.large)
                ResetButton(isRig: false).controlSize(.large)
            }
            .background(.background)
        } else if rig.isAnswering == nil {
            ProgressView("Reaching \(rig.title)")
        }
    }
}

private struct DevicesPage: View {
    let rig: RigModel
    let group: DeviceGroup
    @State private var search = ""

    private var found: [RigDevice] {
        rig.devices.filter { group.holds($0) && (search.isEmpty || $0.name.localizedStandardContains(search)) }
    }

    var body: some View {
        let running = found.filter { $0.state != .off }, off = found.filter { $0.state == .off }
        // Not a List: it cuts rows to 24 points when they all arrive at once, as on launch.
        ScrollView {
            VStack(alignment: .leading, spacing: 22) {
                if let message = rig.message { MessageCard(rig: rig, message: message) }
                if rig.isPaused { PausedNote(rig: rig) }
                if !running.isEmpty {
                    VStack(alignment: .leading, spacing: 14) {
                        TabHeading("Running").accessibilityAddTraits(.isHeader)
                        LazyVGrid(columns: [GridItem(.adaptive(minimum: 260), spacing: 20)], alignment: .leading, spacing: 20) {
                            ForEach(running) { DeviceRow(rig: rig, device: $0) }
                        }
                    }
                }
                if !off.isEmpty {
                    VStack(alignment: .leading, spacing: 0) {
                        TabHeading("Off").padding(.bottom, 8).accessibilityAddTraits(.isHeader)
                        ForEach(off) { device in
                            Divider()
                            DeviceRow(rig: rig, device: device).padding(.vertical, 3).disabled(rig.isPaused)
                        }
                    }
                }
            }
            .padding(.horizontal, 24)
            .padding(.vertical, 20)
        }
        // With no rows it is only as wide as its scroll bar, and the message over it would wrap to nothing.
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .overlay {
            if rig.isAnswering == true, found.isEmpty {
                if search.isEmpty {
                    ContentUnavailableView(
                        group.nothing, systemImage: group.symbol,
                        description: group == .running && !rig.isPaused ? Text("Boot a device from All.") : nil)
                } else {
                    ContentUnavailableView.search(text: search)
                }
            }
        }
        .searchable(text: $search, prompt: "Search")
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
                ContentUnavailableView("Nothing yet", systemImage: "clock", description: Text("Boots, installs and builds are listed here."))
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
        "device.boot": "Boot", "device.stop": "Stop", "install": "Install app", "app.launch": "Open app",
        "app.stop": "Stop app", "app.clear": "Clear app data", "app.uninstall": "Uninstall app", "openUrl": "Open link",
        "rotate": "Rotate", "posture": "Fold", "build.start": "Build",
        "build.end": "Build ended", "build.cancel": "Stop build", "build.install": "Install build",
        "build.download": "Copy build", "build.clear": "Clear builds",
        "pair": "Pair a Mac", "unpair": "Remove a Mac", "rig.pause": "Pause the rig", "rig.resume": "Resume the rig",
    ]
}
