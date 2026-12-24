import MobileRigSetup
import MobileRigStream
import SwiftUI

/// What the panel shows: the first run, the spare Mac's own page, or the Mac you work on.
struct PanelView: View {
    let rig: RigModel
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
                RolePicker(back: Role.saved == .mac ? { finish() } : nil) { panel.picked = $0 } useAlone: {
                    // A phone this Mac reaches itself needs no rig. One can still be set up later, from the panel.
                    UserDefaults.standard.removeObject(forKey: MacSetup.unfinished)
                    Role.mac.save()
                    finish()
                }
            case .rig?: RigPages(model: thisRig) { askAgain() }
            case .mac? where panel.page == .setup || Role.saved != .mac:
                MacSetupPages(rig: rig, model: thisMac) { askAgain() } done: {
                    thisMac.page = .looking
                    finish()
                }
            case .mac?:
                // The first setup ends here by itself; a later one starts from the beginning.
                MacPages(rig: rig).onAppear {
                    panel.picked = nil
                    if thisMac.page == .ready { thisMac.page = .looking }
                }
            }
        }
        // Handed over here: only a view can open a window.
        .onAppear { rig.agent.openWindow = { openWindow(id: "device", value: $0) } }
    }

    private func askAgain() { (panel.picked, panel.asksAgain) = (nil, true) }

    private func finish() {
        panel.picked = nil
        (panel.page, panel.tab) = (.home, .devices)
    }
}

/// The Mac you work on, once it is set up.
private struct MacPages: View {
    let rig: RigModel
    @Environment(Panel.self) private var panel

    var body: some View {
        Group {
            switch panel.page {
            case .home, .setup: HomePage(rig: rig)
            case .add: AddPage(rig: rig)
            case .phone: PairPhonePage(rig: rig) { panel.page = .home }
            case .settings: SettingsPage(rig: rig)
            case .project(let name): ProjectPage(rig: rig, project: name).id(name)
            case .recipeless(let folder): RecipelessPage(folder: folder)
            }
        }
        .task { await rig.watch() }
        .task { await rig.phones.watch() }
    }
}

private struct HomePage: View {
    let rig: RigModel
    @Environment(Panel.self) private var panel

    /// Tabs are about the spare Mac, so there are none without it.
    private var hasTabs: Bool { rig.hasRig && rig.problem == nil && rig.isAnswering == true }

    var body: some View {
        @Bindable var panel = panel
        PanelPage(title: rig.hasRig ? rig.title : rig.myTitle, detail: detail, symbol: rig.hasRig ? "macmini" : "laptopcomputer") {
            RowButton(symbol: "plus", label: rig.canMakeDevices ? "Add a device" : "Pair a phone") { panel.page = .add }
            RowButton(symbol: "gearshape", label: "Settings") { panel.page = .settings }
        } fixed: {
            if hasTabs {
                Picker("Show", selection: $panel.tab) { ForEach(Panel.Tab.allCases, id: \.self) { Text($0.rawValue) } }
                    .panelSwitch()
            }
            if rig.agent.isOn {
                PanelRow(symbol: "sparkles", title: "Agents can control your devices") { Button("Turn Off") { rig.agent.isOn = false } }
            }
            if !hasTabs || panel.tab == .devices {
                if let message = rig.message { MessageCard(rig: rig, message: message) }
                if let asked = rig.deleting { deleteCard(asked) }
            }
        } content: {
            if !rig.hasRig {
                PhoneList(rig: rig)
                Divider()
                PanelLink(symbol: "macmini", title: "Set up a spare Mac", detail: "For emulators, simulators and builds") { panel.page = .setup }
            } else if !hasTabs {
                trouble
                Divider()
                PhoneList(rig: rig)
            } else {
                switch panel.tab {
                case .devices: DevicesTab(rig: rig)
                case .builds: BuildsTab(rig: rig)
                case .rig: RigTab(rig: rig)
                }
            }
        } foot: {
            if hasTabs, panel.tab == .devices, let memory = rig.activity?.memory {
                MemoryBar(memory: memory, devices: rig.activity?.capacity?.devicesBytes ?? 0, capacity: rig.activity?.capacity, isShort: true)
            }
        }
    }

    private var detail: String? {
        if !rig.hasRig { return "Your phones" }
        if rig.needsUpdate { return nil }
        if rig.problem != nil { return "Can’t connect" }
        switch rig.isAnswering {
        case nil: return "Connecting"
        case false?: return "Not answering"
        case true?: return rig.isPaused ? "Paused" : rig.linkText
        }
    }

    /// Why nothing of the spare Mac's can be shown. This Mac's phones stay below it.
    @ViewBuilder private var trouble: some View {
        if let problem = rig.problem {
            PanelSign(title: rig.needsUpdate ? "Update needed" : "Can’t connect", line: problem, symbol: "exclamationmark.triangle")
            if !rig.needsUpdate { Button("Set up…") { panel.page = .setup }.buttonBorderShape(.capsule).frame(maxWidth: .infinity) }
        } else if rig.isAnswering == false {
            PanelSign(title: "The spare Mac is away", line: "Check that it is awake and connected. If it was reset, set it up again.", symbol: "moon.zzz")
            Button("Set up…") { panel.page = .setup }.buttonBorderShape(.capsule).frame(maxWidth: .infinity)
        } else {
            ProgressView("Reaching \(rig.title)").controlSize(.small).frame(maxWidth: .infinity).padding(.vertical, 14)
        }
    }

    private func deleteCard(_ asked: (device: RigDevice, takes: RigBelongings)) -> some View {
        let isRunning = asked.device.state == .running
        return DeleteCard(name: asked.device.name, takes: asked.takes, isRunning: isRunning, place: "on the spare Mac") {
            rig.deleting = nil
            Task { await rig.delete(asked.device, key: asked.takes.key) }
        } cancel: { rig.deleting = nil }
    }
}

private struct DevicesTab: View {
    let rig: RigModel
    @Environment(Panel.self) private var panel

    var body: some View {
        Group {
            if rig.isPaused { PausedNote(rig: rig) }
            if !rig.additions.isEmpty {
                TabHeading("Being added")
                ForEach(rig.additions) { one in
                    AdditionRow(addition: one) { Task { await rig.cancel(one) } } retry: { Task { await rig.retry(one) } }
                }
                if rig.additions.contains(where: { $0.phase != .failed }) {
                    Text("You can close the panel. It goes on; only Cancel ends it.")
                        .font(.subheadline).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }
                Divider()
            }
            if rig.devices.isEmpty, rig.additions.isEmpty {
                PanelSign(title: "No devices yet", line: "Press + to make one on the spare Mac.", symbol: "smartphone", colour: .secondary)
                Divider()
            }
            if !rig.running.isEmpty {
                VStack(spacing: 6) { ForEach(rig.running) { DeviceRow(rig: rig, device: $0) } }
                Divider()
            }
            if rig.isFirstRun, !rig.isPaused, let first = rig.off.first(where: { $0.platform == .android && !$0.isPhone }) {
                FirstDevice(rig: rig, device: first)
                Divider()
            }
            if !rig.off.isEmpty {
                TabHeading("Off")
                VStack(spacing: 6) { ForEach(rig.off) { DeviceRow(rig: rig, device: $0).disabled(rig.isPaused) } }
                Divider()
            }
            PhoneList(rig: rig)
        }
        // For what each device is expected to take.
        .task { await rig.watchStatus(every: .seconds(10)) }
    }
}

/// Straight after setup: one device to boot, and where a project comes in.
private struct FirstDevice: View {
    let rig: RigModel
    let device: RigDevice
    @Environment(Panel.self) private var panel
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        VStack(spacing: 0) {
            PanelSign(title: "Boot your first device", line: "\(device.name), \(device.system). It opens in its own window.", symbol: "smartphone", colour: .green)
            Button("Boot \(device.name)") {
                openWindow(id: "device", value: device.avd)
                NSApp.activate()
                Task { await rig.start(device.avd) }
            }
            .buttonBorderShape(.capsule).controlSize(.large)
        }
        .frame(maxWidth: .infinity)
        .task { await rig.loadProjects() }
        // Not before the rig has said: the row would show, then go.
        if rig.hasProjectList, rig.projects.isEmpty {
            Divider()
            PanelRow(symbol: "shippingbox", title: "Build on the rig") { Button("Add a project…") { Task { await rig.addProject(in: panel) } } }
        }
    }
}

/// The + page: a device on the spare Mac, or a phone of your own.
private struct AddPage: View {
    let rig: RigModel
    @State private var isPhone = false
    @Environment(Panel.self) private var panel

    var body: some View {
        if rig.canMakeDevices, !isPhone {
            NewDevicePages(place: "on the spare Mac", taken: rig.devices.map(\.name) + rig.additions.map(\.name), back: { panel.page = .home }) {
                kinds
            } load: {
                await rig.catalog()
            } create: { new in
                let why = await rig.add(new)
                // To where it can be seen coming.
                if why == nil {
                    if panel.page == .add { (panel.page, panel.tab) = (.home, .devices) }
                } else if !panel.isOpen || panel.page != .add {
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

    private var kinds: some View {
        Picker("Add", selection: $isPhone) {
            Text("New device").tag(false)
            Text("Pair a phone").tag(true)
        }
        .panelSwitch()
    }
}

private struct RecipelessPage: View {
    let folder: URL
    @Environment(Panel.self) private var panel

    var body: some View {
        PanelPage(title: "Add a project", back: { panel.page = .home }) {
            PanelSign(
                title: "No mobilerig.toml in \(folder.lastPathComponent)",
                line: "That file says how the spare Mac builds the project. Your AI agent can write it. Check the commands, then add the folder again.",
                symbol: "doc.text")
        } foot: {
            Button("Cancel") { panel.page = .home }
            Spacer()
            Menu("Ask AI") { AskAI(prompt: AIPrompt.writeRecipe, folder: folder) }.fixedSize()
        }
    }
}

extension RigModel {
    /// Asks for a folder and sends it to the spare Mac, then shows its page.
    func addProject(in panel: Panel) async {
        guard let folder = AppPicker.projectFolder() else { return }
        guard FileManager.default.fileExists(atPath: folder.appending(path: "mobilerig.toml").path) else { return panel.page = .recipeless(folder) }
        (panel.page, panel.tab) = (.home, .builds)
        buildProblem = await add(folder)
        if buildProblem == nil, let added = try? Project(folder: folder).name { panel.page = .project(added) }
    }
}
