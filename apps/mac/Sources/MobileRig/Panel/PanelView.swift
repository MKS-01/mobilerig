import MobileRigSetup
import MobileRigStream
import SwiftUI

/// What the panel shows: the first run, the spare Mac's own page, or the Mac you work on.
struct PanelView: View {
    let rig: RigModel
    /// This Mac's own devices.
    let here: RigModel
    let thisRig: RigFirstRun
    let thisMac: MacSetup
    @AppStorage("role") private var savedRole: String?
    @AppStorage(RigFirstRun.openedPairing) private var openedPairing = false
    @Environment(Panel.self) private var panel
    @Environment(\.openWindow) private var openWindow

    /// Nil while the person still has to say.
    private var role: Role? {
        // Read here so that the page follows a role saved by setup.
        _ = savedRole
        // A rig stays one, also when it was a Mac to work on until it was set up again.
        if let saved = Role.saved, saved == .rig || panel.page != .setup { return saved }
        if thisMac.isUnderWay { return .mac }
        if let picked = panel.picked { return picked }
        // Pairing opened here makes this the spare Mac, also after the panel was closed.
        return openedPairing && savedRole == nil && !panel.asksAgain ? .rig : nil
    }

    var body: some View {
        Group {
            switch role {
            case nil:
                if Role.saved == .mac {
                    RolePicker(back: { finish() }) { panel.picked = $0 }
                } else if panel.hasSpare {
                    RolePicker(back: { panel.hasSpare = false }) { panel.picked = $0 }
                } else {
                    FirstPage {
                        // This Mac's own devices and phones need no rig. One can still be set up later, from the panel.
                        UserDefaults.standard.removeObject(forKey: MacSetup.unfinished)
                        Role.mac.save()
                        finish()
                    } addSpare: { panel.hasSpare = true }
                }
            case .rig?: RigPages(model: thisRig) { askAgain() }
            case .mac? where panel.page == .setup || Role.saved != .mac:
                MacSetupPages(rig: rig, model: thisMac, back: { Role.saved == .mac ? finish() : askAgain() }, leave: Role.saved == .mac ? { finish() } : nil) {
                    thisMac.page = .looking
                    panel.mac = .spare
                    finish()
                }
            case .mac?:
                // The first setup ends here by itself; a later one starts from the beginning.
                MacPages(rig: rig, here: here, setup: thisMac).onAppear {
                    panel.picked = nil
                    if thisMac.page == .ready { thisMac.page = .looking }
                }
                .onChange(of: thisMac.page) { _, page in
                    guard page == .ready else { return }
                    // Ready while the person uses this Mac's devices: they stay there.
                    (thisMac.page, panel.mac) = (.looking, .here)
                }
            }
        }
        // Handed over here: only a view can open a window.
        .onAppear { rig.agent.openWindow = { openWindow(id: "device", value: $0) } }
        .onChange(of: panel.output, initial: true) {
            guard let id = panel.output else { return }
            panel.output = nil
            openWindow.inFront("output", id)
        }
    }

    private func askAgain() { (panel.picked, panel.asksAgain, panel.hasSpare) = (nil, true, true) }

    private func finish() {
        panel.picked = nil
        (panel.page, panel.tab) = (.home, .devices)
    }
}

/// The Mac you work on, once it is set up.
private struct MacPages: View {
    let rig: RigModel
    let here: RigModel
    let setup: MacSetup
    @Environment(Panel.self) private var panel
    @Environment(QuickRunModel.self) private var quick

    private var place: RigModel.Place { rig.hasRig ? panel.mac : .here }
    /// While this Mac is shown only the heading's tooltip is about the spare one, which it learns without this.
    private var showsSpare: Bool { place == .spare || ![.home, .setup, .activity].contains(panel.page) }

    var body: some View {
        Group {
            switch panel.page {
            case .home, .setup:
                HomePage(rig: rig, here: here, setup: setup)
                    .task(id: place) { if place == .here { await here.watch() } }
                    // Not in the section itself, which is only there once this has looked.
                    .task(id: place) { if place == .here { await quick.watch() } }
            case .add, .addPhone: AddPage(rig: place == .here ? here : rig, isPhone: panel.page == .addPhone)
            case .phone: PairPhonePage(rig: rig) { panel.page = .home }
            case .settings: SettingsPage(rig: rig)
            case .activity:
                let shown = place == .here ? here : rig
                ActivityPage(
                    title: place == .here ? rig.myTitle : rig.title, load: shown.load, uses: shown.uses,
                    isAway: shown.isAnswering == false || shown.problem != nil
                ) { panel.page = .home }
                    .task(id: place) { if place == .here { await here.watch() } }
                    .task(id: place) { await shown.watchLoad() }
            case .project(let name): ProjectPage(rig: rig, project: name).id(name)
            case .adding(let folder): AddProjectPage(rig: rig, folder: folder).id(folder)
            }
        }
        .task(id: showsSpare) { if showsSpare { await rig.watch() } else { await rig.refresh() } }
        .task { await rig.phones.watch() }
    }
}

private struct HomePage: View {
    let rig: RigModel
    let here: RigModel
    let setup: MacSetup
    @Environment(Panel.self) private var panel
    @Environment(QuickRunModel.self) private var quick

    private var isHere: Bool { !rig.hasRig || panel.mac == .here }
    /// The Mac shown.
    private var model: RigModel { isHere ? here : rig }
    /// The spare Mac's tabs need it to answer; this Mac's ports and storage are always there.
    private var hasTabs: Bool { isHere || (rig.problem == nil && rig.isAnswering == true) }
    private var tab: Panel.Tab { isHere ? panel.hereTab : panel.tab }

    var body: some View {
        @Bindable var panel = panel
        PanelPage(title: isHere ? rig.myTitle : rig.title, detail: detail, mac: rig.hasRig ? $panel.mac : nil, symbol: isHere ? "laptopcomputer" : "macmini") {
            RowButton(symbol: "plus", label: model.canMakeDevices ? "Add a device" : "Pair a phone") { panel.page = .add }
            RowButton(symbol: "gearshape", label: "Settings") { panel.page = .settings }
        } fixed: {
            if hasTabs {
                Picker("Show", selection: isHere ? $panel.hereTab : $panel.tab) { ForEach(Panel.Tab.all(model.place), id: \.self) { Text($0.rawValue) } }
                    .panelSwitch()
            }
            if let note = setup.note {
                PanelLink(
                    symbol: note.isBad ? "exclamationmark.triangle" : "macmini", colour: note.isBad ? .orange : .blue, title: note.title, detail: note.detail
                ) { panel.page = .setup }
            }
            if rig.agent.isOn {
                PanelRow(symbol: "sparkles", title: "Agents can control your devices") { Button("Turn Off") { rig.agent.isOn = false } }
            }
            if !hasTabs || tab == .devices {
                if let message = rig.message { MessageCard(rig: rig, message: message) }
                if isHere, let message = here.message { MessageCard(rig: here, message: message) }
                if isHere, let problem = quick.problem { PanelCard(text: problem) { Button("OK") { quick.problem = nil } } }
                if let asked = model.deleting { deleteCard(asked) }
            }
        } content: {
            if isHere, tab == .devices {
                if here.isAnswering == true {
                    DevicesTab(rig: here, phones: rig, quick: quick)
                } else {
                    if quick.isOffered {
                        ForEach(quick.apps) { DroidsimAppRow(app: $0, quick: quick, here: here) }
                        DroidsimRow(quick: quick, here: here)
                        Divider()
                    }
                    if here.isAnswering == false || here.problem != nil {
                        PanelSign(title: "No emulators or simulators", line: here.problem ?? here.noAnswer, symbol: "exclamationmark.triangle")
                    } else {
                        Looking("Looking for devices")
                    }
                    Divider()
                    PhoneList(rig: rig)
                }
                if !rig.hasRig, setup.note == nil {
                    Divider()
                    PanelLink(symbol: "macmini", title: "Set up a spare Mac", detail: "Runs devices and builds for this one") { panel.setUpSpare() }
                }
            } else if !hasTabs {
                trouble
                Divider()
                PhoneList(rig: rig)
            } else {
                switch tab {
                case .devices: DevicesTab(rig: rig, phones: rig)
                case .ports: PortsTab()
                case .storage: StorageTab()
                case .builds: BuildsTab(rig: rig)
                case .rig: RigTab(rig: rig)
                }
            }
        } foot: {
            let memory = model.activity?.memory, isOnWiFi = !isHere && rig.isOnWiFi
            if hasTabs, tab == .devices, memory != nil || isOnWiFi {
                VStack(spacing: 10) {
                    if let memory {
                        MemoryBar(memory: memory, devices: model.activity?.capacity?.devicesBytes ?? 0, isShort: true)
                        LoadLine(load: model.load, place: isHere ? "" : " on the spare Mac") { panel.page = .activity }
                            .task(id: model.place) { await model.watchLoad() }
                    }
                    if isOnWiFi { FactRow(name: "Link", value: "Wi-Fi, the cable is out") }
                }
            }
        }
    }

    private var detail: String? {
        if isHere {
            guard rig.hasRig else { return "Devices, ports and storage" }
            return rig.isAnswering == true ? "Spare Mac connected" : rig.isAnswering == nil ? nil : "Spare Mac not connected"
        }
        if rig.needsUpdate { return nil }
        if rig.problem != nil { return "Can’t connect" }
        switch rig.isAnswering {
        case nil: return "Connecting"
        case false?: return rig.isUnplugged ? "Unplugged" : "Not answering"
        case true?: return rig.isPaused ? "Paused" : rig.linkText
        }
    }

    /// Why nothing of the spare Mac's can be shown. This Mac's phones stay below it.
    @ViewBuilder private var trouble: some View {
        if let problem = rig.problem {
            PanelSign(title: rig.needsUpdate ? "Update needed" : "Can’t connect", line: problem, symbol: "exclamationmark.triangle")
            if !rig.needsUpdate { Button("Set up…") { panel.setUpSpare() }.buttonBorderShape(.capsule).frame(maxWidth: .infinity) }
        } else if rig.isUnplugged, rig.wireless != nil {
            PanelSign(title: "No cable and no Wi-Fi", line: "Connect the Thunderbolt cable, or put both Macs on the same Wi-Fi. This page comes back by itself.", symbol: "wifi.slash", colour: .secondary)
            leftRunning
        } else if rig.isUnplugged {
            PanelSign(title: "The cable is unplugged", line: "Connect the Thunderbolt cable to the spare Mac. This page comes back by itself.", symbol: "cable.connector", colour: .secondary)
            leftRunning
        } else if rig.isAnswering == false {
            PanelSign(title: "The spare Mac is away", line: "Check that it is awake and connected. If it was reset, set it up again.", symbol: "moon.zzz")
            Button("Set up…") { panel.setUpSpare() }.buttonBorderShape(.capsule).frame(maxWidth: .infinity)
            leftRunning
        } else {
            Looking("Reaching \(rig.title)")
        }
    }

    @ViewBuilder private var leftRunning: some View {
        if let build = rig.buildLeftRunning {
            Divider()
            PanelLink(symbol: "shippingbox", title: "\(build.project), build \(build.id)", detail: rig.isUnplugged ? "Was building. It goes on without the cable." : "Was building when last seen") {
                panel.page = .project(build.project)
            }
        }
    }

    private func deleteCard(_ asked: (device: RigDevice, takes: RigBelongings)) -> some View {
        let isRunning = asked.device.state == .running
        return DeleteCard(name: asked.device.name, takes: asked.takes, isRunning: isRunning, place: model.isHere ? "on this Mac" : "on the spare Mac") {
            model.deleting = nil
            Task { await model.delete(asked.device, key: asked.takes.key) }
        } cancel: { model.deleting = nil }
    }
}

/// What runs comes first, then what was used last. The rest is folded: Xcode alone brings a dozen simulators.
private struct DevicesTab: View {
    let rig: RigModel
    /// Phones are this Mac's, whichever Mac is shown.
    let phones: RigModel
    /// For this Mac only.
    var quick: QuickRunModel?
    @State private var isUnfolded = false
    private static let shown = 3

    var body: some View {
        Group {
            if rig.isPaused { PausedNote(rig: rig) }
            if !rig.additions.isEmpty {
                TabHeading("Being added")
                ForEach(rig.additions) { one in
                    AdditionRow(addition: one) { Task { await rig.cancel(one) } } retry: { Task { await rig.retry(one) } }
                }
                if rig.additions.contains(where: { $0.phase != .failed }) {
                    Hint("You can close the panel. It goes on; only Cancel ends it.")
                }
                Divider()
            }
            if rig.devices.isEmpty, rig.additions.isEmpty {
                if rig.isHere {
                    FirstChoices(hasPhone: !ownPhones.isEmpty)
                } else {
                    PanelSign(
                        title: "No devices yet", line: "Press + to make one on the spare Mac\(ownPhones.isEmpty ? ", or to pair a phone" : "").",
                        symbol: "smartphone", colour: .secondary)
                }
                if hasOpen || hasReady { Divider() }
            }
            if hasOpen {
                VStack(spacing: 2) {
                    ForEach(rig.running) { DeviceRow(rig: rig, device: $0) }
                    if let quick { ForEach(openApps) { DroidsimAppRow(app: $0, quick: quick, here: rig) } }
                    // One on the rig's USB that can't be used says why here. It is no device to boot.
                    ForEach(rig.off.filter(\.isPhone)) { DeviceRow(rig: rig, device: $0) }
                    ForEach(ownPhones) { DeviceRow(rig: phones, device: $0) }
                }
                if hasReady { Divider() }
            }
            if let first {
                FirstDevice(rig: rig, device: first)
                Divider()
            }
            if hasReady { ready }
        }
        // For what each device is expected to take.
        .task { await rig.watchStatus(every: .seconds(10)) }
    }

    private var ready: some View {
        let isAll = isUnfolded || !isFoldable
        return VStack(alignment: .leading, spacing: 2) {
            TabHeading(rig.isPaused ? "Off" : "Ready to boot")
            if let quick, quick.isOffered { DroidsimRow(quick: quick, here: rig) }
            ForEach(isAll ? off : Array(off.prefix(Self.shown))) { DeviceRow(rig: rig, device: $0).disabled(rig.isPaused) }
            if isAll, let quick { ForEach(otherApps) { DroidsimAppRow(app: $0, quick: quick, here: rig) } }
            if isFoldable { fold }
        }
    }

    private var fold: some View {
        let devices = max(0, off.count - Self.shown), apps = otherApps.count
        let mixed = devices > 0 && apps > 0
        let more = mixed ? "\(devices + apps) more" : devices > 0 ? "\(devices) more devices" : "\(apps) more droidsim apps"
        let detail = "\(devices) \(devices == 1 ? "device" : "devices"), \(apps) droidsim \(apps == 1 ? "app" : "apps")"
        return PanelLink(
            symbol: "square.stack", title: isUnfolded ? "Show fewer" : more, detail: mixed && !isUnfolded ? detail : nil,
            chevron: isUnfolded ? "chevron.up" : "chevron.down"
        ) { isUnfolded.toggle() }
    }

    /// The one to begin with, until any was used. With a spare Mac this one's own devices are no first step.
    private var first: RigDevice? {
        guard rig.isFirstRun, !rig.isPaused else { return nil }
        guard rig.isHere else { return off.first { $0.platform == .android } }
        return phones.hasRig || hasOpen ? nil : off.first { $0.platform == .ios } ?? off.first
    }

    /// Folding a single row away would save nothing.
    private var isFoldable: Bool { max(0, off.count - Self.shown) + otherApps.count > 1 }
    private var hasOpen: Bool { !rig.running.isEmpty || !openApps.isEmpty || !ownPhones.isEmpty || rig.off.contains(where: \.isPhone) }
    private var hasReady: Bool { !off.isEmpty || quick?.isOffered == true }
    /// What can be booted.
    private var off: [RigDevice] { rig.off.filter { !$0.isPhone } }
    private var ownPhones: [RigDevice] { phones.phones.devices.filter { $0.state == .running } + phones.phones.devices.filter { $0.state != .running } }
    private var apps: [QuickRunModel.App] { quick?.isOffered == true ? quick?.apps ?? [] : [] }
    /// Running, or ended in a way the person should see.
    private var openApps: [QuickRunModel.App] { apps.filter { quick?.runs[$0.id] != nil || quick?.endings[$0.id] != nil } }
    private var otherApps: [QuickRunModel.App] { apps.filter { quick?.runs[$0.id] == nil && quick?.endings[$0.id] == nil } }
}

/// Straight after setup: one device to boot, and where a project comes in.
private struct FirstDevice: View {
    let rig: RigModel
    let device: RigDevice
    @Environment(Panel.self) private var panel
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        VStack(spacing: 0) {
            PanelSign(title: "Boot your first device", line: "\(device.name), \(device.system). It opens in its own window.", symbol: device.symbol, colour: device.platform.colour)
            Button("Boot \(device.name)") {
                openWindow.inFront("device", rig.windowID(device.avd))
                Task { await rig.start(device.avd) }
            }
            .buttonBorderShape(.capsule).controlSize(.large)
        }
        .frame(maxWidth: .infinity)
        .task { if !rig.isHere { await rig.loadProjects() } }
        // Not before the rig has said: the row would show, then go. Nothing is built on this Mac.
        if !rig.isHere, rig.hasProjectList, rig.projects.isEmpty {
            Divider()
            PanelRow(symbol: "shippingbox", title: "Build on the rig") { Button("Add a project…") { rig.addProject(in: panel) } }
        }
    }
}

/// On a Mac with no device yet: each kind it could have, and what that takes. Looked up again while it shows, as the
/// person installs things meanwhile.
private struct FirstChoices: View {
    let hasPhone: Bool
    @State private var tools: MacTools?
    @Environment(Panel.self) private var panel
    @Environment(\.openURL) private var openURL

    var body: some View {
        Group {
            if let tools {
                PanelSign(title: "Pick what to run here", line: "This list goes as soon as there is a device.", symbol: "laptopcomputer", colour: .secondary)
                if tools.hasXcode {
                    row("iphone", "iPhone and iPad simulators", "Add iOS in Xcode › Settings › Components", "file:///Applications/Xcode.app")
                } else {
                    row("iphone", "iPhone and iPad simulators", "Install Xcode, then open it once", "macappstore://apps.apple.com/app/id497799835")
                }
                switch tools.android {
                case .missing: row("smartphone", "Android emulators", "Install Android Studio, then open it once", "https://developer.android.com/studio")
                case .unopened: row("smartphone", "Android emulators", "Open Android Studio and finish its setup", studio)
                case .onlyInStudio: row("smartphone", "Android emulators", "Add one in Android Studio’s Device Manager", studio)
                case .ready: PanelLink(symbol: "smartphone", title: "Android emulators", detail: "Make one") { panel.page = .add }
                }
                if !hasPhone {
                    let needs = !tools.hasXcode && tools.android == .missing
                    PanelLink(symbol: "laptopcomputer.and.iphone", title: "Your own phone", detail: needs ? "Android or iPhone. Needs one of these too" : "Pair it over Wi-Fi") {
                        panel.page = .addPhone
                    }
                }
            } else {
                Looking("Looking at what this Mac has")
            }
        }
        .task {
            while !Task.isCancelled {
                tools = await MacTools.look()
                try? await Task.sleep(for: .seconds(3))
            }
        }
    }

    private var studio: String { URL(filePath: AndroidTools.studio).absoluteString }

    private func row(_ symbol: String, _ title: String, _ detail: String, _ link: String) -> some View {
        PanelLink(symbol: symbol, title: title, detail: detail) { openURL(URL(string: link)!) }
    }
}

/// The + page: a device on the spare Mac, or a phone of your own.
private struct AddPage: View {
    let rig: RigModel
    @State var isPhone: Bool
    @Environment(Panel.self) private var panel

    var body: some View {
        if rig.canMakeDevices, !isPhone {
            NewDevicePages(
                place: rig.isHere ? "on this Mac" : "on the spare Mac",
                toolsHint: rig.isHere ? studioHint : "Press Check again in Settings there.",
                taken: rig.devices.map(\.name) + rig.additions.map(\.name), back: { panel.page = .home }
            ) {
                kinds
            } load: {
                await rig.catalog()
            } create: { new in
                let why = await rig.add(new)
                // To where it can be seen coming.
                if why == nil {
                    if isShown { (panel.page, panel.tab, panel.hereTab) = (.home, .devices, .devices) }
                } else if !panel.isOpen || !isShown {
                    rig.message = .init(avd: "", text: "\(new.name) was not created. \(why ?? "")", asks: false)
                }
                return why
            }
        } else {
            PanelPage(title: rig.canMakeDevices ? "Add a device" : "Pair a phone", back: { panel.page = .home }) {
                if rig.canMakeDevices { kinds }
                Text(NoPhones.line).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                PairButtons()
            } foot: {}
        }
    }

    private var isShown: Bool { panel.page == .add || panel.page == .addPhone }

    private var studioHint: String {
        switch MacTools.android() {
        case .missing: "Install Android Studio, then open it once."
        case .unopened: "Open Android Studio and finish its setup."
        case .onlyInStudio, .ready: "Add a device in Android Studio’s Device Manager instead. It is listed here too."
        }
    }

    private var kinds: some View {
        Picker("Add", selection: $isPhone) {
            Text("New device").tag(false)
            Text("Pair a phone").tag(true)
        }
        .panelSwitch()
    }
}

/// Every new project passes here: the commands are read before anything is sent. Without a `mobilerig.toml`, the person's
/// own agent writes one first.
private struct AddProjectPage: View {
    let rig: RigModel
    let folder: URL
    @State private var recipe: String?
    @State private var hasAsked = false
    @Environment(Panel.self) private var panel

    private var name: String { folder.lastPathComponent }

    var body: some View {
        PanelPage(title: "Add a project", detail: name, back: leave) {
            if let recipe {
                PanelSign(title: "Check the commands", line: "These run on the spare Mac when you press Build.", symbol: "checkmark", colour: .green)
                Text(recipe).font(.system(size: 11, design: .monospaced)).textSelection(.enabled)
                    .padding(12).frame(maxWidth: .infinity, alignment: .leading)
                    .background(.black.opacity(0.25), in: .rect(cornerRadius: 10))
            } else {
                PanelSign(
                    title: "No mobilerig.toml yet", line: "It says how the spare Mac builds \(name). Your AI agent can write it from the project.",
                    symbol: "sparkles", colour: .secondary)
                if hasAsked {
                    HStack(spacing: 8) {
                        ProgressView().controlSize(.small)
                        Hint(AskAI.hasClaudeCode ? "Press Return in Claude Code. The file shows here once it is written." : "Paste the prompt into your agent. The file shows here once it is written.")
                    }
                }
            }
        } foot: {
            if recipe != nil {
                Button("Cancel", action: leave)
                Spacer()
                Button("Add project") { rig.addProject(folder, in: panel) }.disabled(rig.sending != nil || rig.isPaused)
            } else {
                if AskAI.hasClaudeCode { Button("Copy prompt") { ask(byLink: false) } }
                Spacer()
                Button(AskAI.hasClaudeCode ? "Set up with AI" : "Copy prompt for AI") { ask(byLink: AskAI.hasClaudeCode) }
            }
        }
        .task {
            while !Task.isCancelled {
                let text = try? String(contentsOf: folder.appending(path: "mobilerig.toml"), encoding: .utf8)
                recipe = text.flatMap { $0.isEmpty ? nil : $0 }
                try? await Task.sleep(for: .seconds(1))
            }
        }
    }

    private func ask(byLink: Bool) {
        hasAsked = true
        if byLink { AskAI.open(AIPrompt.writeRecipe, in: folder) } else { NSPasteboard.copy(AIPrompt.writeRecipe) }
    }

    private func leave() { (panel.page, panel.tab) = (.home, .builds) }
}

extension RigModel {
    /// Asks for a folder, then shows what it would run.
    /// Not async: from inside a Task the picker would block the main queue, which its own contents need.
    func addProject(in panel: Panel) {
        guard let folder = AppPicker.projectFolder("Choose your project's folder. It has to be a git repository.") else { return }
        panel.page = .adding(folder)
    }

    /// Sends the folder to the spare Mac, then shows its page.
    func addProject(_ folder: URL, in panel: Panel) {
        (panel.page, panel.tab) = (.home, .builds)
        Task {
            buildProblem = await add(folder)
            if buildProblem == nil, let added = try? Project(folder: folder).name { panel.page = .project(added) }
        }
    }
}
