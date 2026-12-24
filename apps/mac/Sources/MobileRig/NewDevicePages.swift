import MobileRigStream
import SwiftUI

private enum NewDeviceKind: String, CaseIterable {
    case android = "Android", iPhone = "iPhone", iPad = "iPad"

    func holds(_ model: RigCatalog.Model) -> Bool {
        switch self {
        case .android: model.platform == .android
        case .iPhone: model.platform == .ios && model.family != .tablet
        case .iPad: model.platform == .ios && model.family == .tablet
        }
    }
}

/// Making an emulator or simulator, on either Mac: one form, with a page to pick the model and one for the system.
struct NewDevicePages<Top: View>: View {
    /// "on the spare Mac", or "on this Mac" there.
    let place: String
    /// Names that are in use.
    let taken: [String]
    let back: () -> Void
    /// What stands over the form, such as the choice between a device and a phone.
    @ViewBuilder let top: Top
    let load: () async -> (catalog: RigCatalog?, problem: String?)
    /// Nil once it is on its way, else why not.
    let create: (RigNewDevice) async -> String?

    private enum Step { case form, model, system }
    @State private var step = Step.form
    @State private var kind = NewDeviceKind.android
    @State private var catalog: RigCatalog?
    @State private var problem: String?
    @State private var chosen: String?
    @State private var system = ""
    @State private var name = ""
    /// The name the form filled in, which a change of model may replace. One a person typed stays.
    @State private var suggested = ""
    @State private var showsAll = false
    @State private var isCreating = false

    var body: some View {
        Group {
            switch step {
            case .form: form
            case .model: modelPage
            case .system: systemPage
            }
        }
        .task { if catalog == nil { await look() } }
    }

    // MARK: The pages

    private var form: some View {
        PanelPage(title: "Add a device", back: back) {
            top
            if let catalog {
                if let model {
                    choice("Model", model.name) { step = .model }
                    Divider()
                    facts(catalog, model)
                } else {
                    kinds
                    PanelSign(title: "None can be made", line: nothing, symbol: kind == .android ? "smartphone" : "iphone", colour: .secondary)
                }
            } else if let problem {
                PanelSign(title: "Can’t list the models", line: problem, symbol: "exclamationmark.triangle")
                Button("Try again") { Task { await look() } }.buttonBorderShape(.capsule).frame(maxWidth: .infinity)
            } else {
                ProgressView("Looking up what can be made").controlSize(.small).frame(maxWidth: .infinity).padding(.vertical, 20)
            }
        } foot: { createButton }
    }

    private var modelPage: some View {
        PanelPage(title: "Model", detail: "New device \(place)", back: { step = .form }) {
        } fixed: {
            kinds
        } content: {
            if models.isEmpty { PanelSign(title: "None can be made", line: nothing, symbol: kind == .android ? "smartphone" : "iphone", colour: .secondary) }
            VStack(spacing: 2) {
                ForEach(showsAll ? models : Array(models.prefix(7))) { model in
                    PickRow(name: model.name, isPicked: model.id == chosen) {
                        choose(model)
                        step = .system
                    }
                }
            }
            if !showsAll, models.count > 7 {
                PickRow(name: "All \(models.count) models", detail: "›", isPicked: false) { showsAll = true }.foregroundStyle(.secondary)
            }
        } foot: {}
        .onChange(of: kind) { showsAll = false }
    }

    private var systemPage: some View {
        PanelPage(title: model?.name ?? "System", back: { step = .form }) {
            TabHeading("System")
            VStack(spacing: 2) {
                ForEach(systems) { one in PickRow(name: one.name, detail: words(for: one), isPicked: one.id == system) { system = one.id } }
            }
            Divider()
            if let catalog, let model { facts(catalog, model, hasSystem: false) }
        } foot: { createButton }
    }

    private var kinds: some View {
        Picker("Kind", selection: $kind) { ForEach(NewDeviceKind.allCases, id: \.self) { Text($0.rawValue).tag($0) } }
            .panelSwitch()
    }

    @ViewBuilder private func facts(_ catalog: RigCatalog, _ model: RigCatalog.Model, hasSystem: Bool = true) -> some View {
        HStack {
            Text("Name")
            TextField("Name", text: $name).labelsHidden().textFieldStyle(.roundedBorder).multilineTextAlignment(.trailing)
                .onSubmit { if canCreate { make() } }
        }
        Divider()
        if hasSystem {
            choice("System", picked.map { $0.downloadBytes == nil ? $0.name : "\($0.name) · download" } ?? "") { step = .system }
            Divider()
        }
        FactRow(name: "Memory", value: "About \(Int((Double(model.memBytes) / 1_073_741_824).rounded())) GB while it runs")
        if let picked {
            Divider()
            FactRow(name: "Disk", value: "About \(size(picked.diskBytes)) of \(size(catalog.freeBytes)) free")
        }
        Text(problem ?? hint ?? listNote ?? "Made \(place). It is listed, off, when ready.")
            .font(.subheadline).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
    }

    private func choice(_ title: String, _ value: String, open: @escaping () -> Void) -> some View {
        Button(action: open) {
            HStack(spacing: 6) {
                Text(title)
                Spacer()
                Text(value).foregroundStyle(.secondary)
                Image(systemName: "chevron.right").imageScale(.small).foregroundStyle(.secondary).accessibilityHidden(true)
            }
            .lineLimit(1).frame(minHeight: 24).contentShape(.rect)
        }
        .buttonStyle(.plain)
    }

    @ViewBuilder private var createButton: some View {
        if model != nil {
            Spacer()
            Button(isCreating ? "Creating…" : "Create", action: make).disabled(!canCreate)
        }
    }

    private var nothing: String {
        kind == .android ? "Android’s tools are missing \(place). Press Check again in the panel there."
            : "Simulators come with Xcode. Install it \(place), then open it once."
    }

    private func size(_ bytes: Int) -> String { "\(Int((Double(bytes) / 1_000_000_000).rounded())) GB" }

    private func words(for system: RigCatalog.System) -> String? {
        if let bytes = system.downloadBytes { return "\(bytes.formatted(.byteCount(style: .file))) download" }
        return system.platform == .android ? "already there" : nil
    }

    // MARK: What is chosen

    private var models: [RigCatalog.Model] { catalog?.models.filter { kind.holds($0) && !$0.systems.isEmpty } ?? [] }
    private var model: RigCatalog.Model? { catalog?.models.first { $0.id == chosen } }
    private var systems: [RigCatalog.System] { catalog?.systems.filter { model?.systems.contains($0.id) == true } ?? [] }
    private var picked: RigCatalog.System? { systems.first { $0.id == system } }
    private var isShort: Bool { picked.map { $0.diskBytes > catalog?.freeBytes ?? 0 } ?? false }
    private var trimmed: String { name.trimmingCharacters(in: .whitespaces) }
    private func isTaken(_ name: String) -> Bool { taken.contains { $0.caseInsensitiveCompare(name) == .orderedSame } }

    private var canCreate: Bool {
        !isCreating && model != nil && picked != nil && !isShort && RigNewDevice.isName(trimmed) && !isTaken(trimmed)
    }

    private var hint: String? {
        if isShort { return "There is not enough room \(place). Delete a device first." }
        if trimmed.isEmpty { return "Give it a name." }
        if isTaken(trimmed) { return "There is already a device with this name." }
        return RigNewDevice.isName(trimmed) ? nil : "Use up to 40 letters, numbers and spaces, starting with a letter or number."
    }

    private var listNote: String? {
        catalog?.isPartial == true && kind == .android ? "Google’s list did not load, so only what is already there is shown." : nil
    }

    private func choose(_ model: RigCatalog.Model?) {
        guard let model else { return chosen = nil }
        chosen = model.id
        // What is there already comes first: nobody should wait for a download they did not ask for.
        if !systems.contains(where: { $0.id == system }) { system = (systems.first { $0.downloadBytes == nil } ?? systems.first)?.id ?? "" }
        if name == suggested || trimmed.isEmpty {
            suggested = ([model.name] + (2...99).map { "\(model.name) \($0)" }).first { !isTaken($0) } ?? model.name
            name = suggested
        }
    }

    private func look() async {
        problem = nil
        let answer = await load()
        (catalog, problem) = (answer.catalog, answer.problem)
        // iOS alone, on a rig without Android's tools.
        if models.isEmpty, let kind = NewDeviceKind.allCases.first(where: { kind in catalog?.models.contains { kind.holds($0) && !$0.systems.isEmpty } == true }) {
            self.kind = kind
        }
        choose(models.first)
    }

    private func make() {
        guard let model, let picked else { return }
        (isCreating, problem) = (true, nil)
        Task {
            problem = await create(RigNewDevice(model: model.id, system: picked.id, name: trimmed))
            isCreating = false
        }
    }
}

/// One of a list to pick from, with a tick on the one that is picked.
private struct PickRow: View {
    let name: String
    var detail: String?
    let isPicked: Bool
    let pick: () -> Void
    @State private var isPointedAt = false

    var body: some View {
        Button(action: pick) {
            HStack {
                Text(name)
                Spacer()
                if let detail { Text(detail).foregroundStyle(.secondary) }
                if isPicked { Image(systemName: "checkmark").foregroundStyle(.blue).exactColour() }
            }
            .lineLimit(1)
            .padding(.horizontal, 8)
            .frame(minHeight: 32)
            .background(.primary.opacity(isPicked ? 0.1 : isPointedAt ? 0.06 : 0), in: .rect(cornerRadius: 8))
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .onHover { isPointedAt = $0 }
        .accessibilityAddTraits(isPicked ? .isSelected : [])
    }
}

/// A device on its way, or why it did not come.
struct AdditionRow: View {
    let addition: RigAddition
    /// Ends it, or takes a failed one off the list.
    let cancel: () -> Void
    let retry: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 12) {
                Image(systemName: addition.platform == .ios ? "iphone" : "smartphone")
                    .symbolRenderingMode(.monochrome)
                    .foregroundStyle(hasFailed ? .orange : addition.platform == .ios ? .blue : .green).exactColour()
                    .frame(width: 24).accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 1) {
                    Text(hasFailed ? "\(addition.name) was not created" : addition.name).fontWeight(.semibold)
                    if !hasFailed { Text(line).font(.subheadline).foregroundStyle(.secondary).monospacedDigit() }
                }
                Spacer(minLength: 8)
                if hasFailed || addition.phase != .creating {
                    RowButton(symbol: "xmark", label: hasFailed ? "Remove \(addition.name) from the list" : "Cancel \(addition.name)", action: cancel)
                }
            }
            if hasFailed {
                Text(line).font(.subheadline).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                Button("Try again", action: retry).buttonBorderShape(.capsule)
            } else {
                bar
            }
        }
        .accessibilityElement(children: .contain)
    }

    private var hasFailed: Bool { addition.phase == .failed }

    @ViewBuilder private var bar: some View {
        if let part = addition.downloaded, part < 1 { DoneBar(done: part) } else { WaitingBar() }
    }

    private var line: String {
        switch addition.phase {
        case .failed: return addition.error ?? "It gave no reason."
        case .waiting: return "Waiting for another one"
        case .creating: return "Creating…"
        case .downloading:
            guard let part = addition.downloaded, let done = addition.doneBytes, let total = addition.totalBytes else {
                return "Downloading \(addition.systemName)"
            }
            if part >= 1 { return "Unpacking \(addition.systemName)" }
            let gb = { (bytes: Int) in (Double(bytes) / 1_000_000_000).formatted(.number.precision(.fractionLength(1))) }
            return "Downloading \(addition.systemName) · \(gb(done)) of \(gb(total)) GB"
        }
    }
}

/// What a delete is asked with.
private enum DeleteWords {
    static func title(_ name: String, isRunning: Bool) -> String { isRunning ? "\(name) is running. Delete it?" : "Delete \(name)?" }

    static func line(_ takes: RigBelongings, isRunning: Bool, on place: String) -> String {
        // One that never booted has nothing of anyone's in it.
        if !isRunning, takes.system == nil, let bytes = takes.bytes, bytes < 50_000_000 { return "It has no apps or data yet. This can’t be undone." }
        let open = takes.openOn.isEmpty ? "" : "\(takes.openOn.formatted(.list(type: .and))) \(takes.openOn.count == 1 ? "has" : "have") it open. "
        let start = isRunning ? "It is stopped first, then its apps and their data go." : "Its apps and their data go too."
        let system = takes.system.map { " So does \($0), which no other device uses." } ?? ""
        let frees = takes.bytes.map { "frees \($0.formatted(.byteCount(style: .file))) \(place) and " } ?? ""
        return "\(open)\(start)\(system) This \(frees)can’t be undone."
    }
}

/// Asked in place before a device goes, on either Mac.
struct DeleteCard: View {
    let name: String
    let takes: RigBelongings
    let isRunning: Bool
    let place: String
    let delete: () -> Void
    let cancel: () -> Void

    var body: some View {
        PanelCard(text: DeleteWords.title(name, isRunning: isRunning) + "\n" + DeleteWords.line(takes, isRunning: isRunning, on: place), symbol: "trash") {
            Button("Delete", role: .destructive, action: delete)
            Button("Cancel", role: .cancel, action: cancel)
        }
    }
}
