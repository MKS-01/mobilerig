import MobileRigStream
import SwiftUI

/// Everything about a new emulator or simulator on one sheet, on either Mac.
struct NewDeviceSheet: View {
    enum Kind: String, CaseIterable, Identifiable {
        case android = "Android", iPhone = "iPhone", iPad = "iPad"
        var id: Self { self }

        func holds(_ model: RigCatalog.Model) -> Bool {
            switch self {
            case .android: model.platform == .android
            case .iPhone: model.platform == .ios && model.family != .tablet
            case .iPad: model.platform == .ios && model.family == .tablet
            }
        }
    }

    /// "on the spare Mac", or "on this Mac" there.
    let place: String
    /// Names that are in use.
    let taken: [String]
    let load: () async -> (catalog: RigCatalog?, problem: String?)
    /// Nil once it is on its way, else why not.
    let create: (RigNewDevice) async -> String?

    @State var kind = Kind.android
    @State var catalog: RigCatalog?
    @State private var problem: String?
    @State private var chosen: String?
    @State private var system = ""
    @State private var name = ""
    /// The name the sheet filled in, which a change of model may replace. One a person typed stays.
    @State private var suggested = ""
    @State private var showsAll = false
    @State private var isCreating = false
    @Environment(\.dismiss) private var dismiss

    private static let first = 9

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Text("New device \(place)").font(.title3.weight(.semibold)).accessibilityAddTraits(.isHeader)
                Spacer()
                Picker("Kind", selection: $kind) { ForEach(Kind.allCases) { Text($0.rawValue).tag($0) } }
                    .pickerStyle(.segmented).labelsHidden().fixedSize()
            }
            .padding(.horizontal, 20).padding(.vertical, 14)
            Divider()
            if let catalog { picker(catalog) } else { waiting }
            Divider()
            HStack(spacing: 10) {
                if let words = catalog == nil ? nil : problem ?? listNote {
                    Text(words).font(.subheadline).foregroundStyle(.secondary).lineLimit(2).fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 12)
                Button("Cancel", role: .cancel) { dismiss() }.keyboardShortcut(.cancelAction)
                Button(isCreating ? "Creating…" : "Create", action: make).disabled(!canCreate)
            }
            .buttonStyle(.bordered).buttonBorderShape(.capsule).controlSize(.large)
            .padding(.horizontal, 20).padding(.vertical, 14)
        }
        .frame(width: 620, height: 500)
        .task { if catalog == nil { await look() } else { choose(models.first) } }
        .onChange(of: kind) {
            (showsAll, problem) = (false, nil)
            choose(models.first)
        }
        .onChange(of: chosen) { choose(model) }
    }

    // MARK: What is on it

    private var waiting: some View {
        Group {
            if let problem {
                EmptyState(title: "Can’t list the models", symbol: "exclamationmark.triangle", line: problem) {
                    Button("Try again") { Task { await look() } }
                }
            } else {
                ProgressView("Looking up what can be made").controlSize(.small)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    @ViewBuilder private func picker(_ catalog: RigCatalog) -> some View {
        if models.isEmpty {
            Group {
                if kind == .android {
                    EmptyState(title: "No emulators here yet", symbol: "smartphone", line: "Android’s tools are missing \(place). Press Check every step again in its window there.")
                } else {
                    EmptyState(title: "No simulators here yet", symbol: "iphone", line: "They come with Xcode. Install it \(place), then open it once.")
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            HStack(spacing: 0) {
                list.frame(width: 214)
                Divider()
                details(catalog).padding(20).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
            }
        }
    }

    private var list: some View {
        List(selection: $chosen) {
            ForEach(showsAll ? models : Array(models.prefix(Self.first))) { model in
                Label {
                    Text(model.name).lineLimit(1)
                } icon: {
                    ModelIcon(model: model)
                }
                .help(model.name)
                .listRowSeparator(.hidden)
                .tag(model.id)
            }
            if !showsAll, models.count > Self.first {
                Button { showsAll = true } label: {
                    HStack(spacing: 4) {
                        Text("All \(models.count) models")
                        Image(systemName: "chevron.down").imageScale(.small)
                    }
                    .font(.subheadline).foregroundStyle(.secondary).contentShape(.rect)
                }
                .buttonStyle(.plain)
                .listRowSeparator(.hidden)
                .selectionDisabled()
            }
        }
        .scrollContentBackground(.hidden)
        .environment(\.defaultMinListRowHeight, 28)
    }

    private func details(_ catalog: RigCatalog) -> some View {
        VStack(spacing: 18) {
            if let model { ModelDrawing(model: model).frame(height: 160) }
            Grid(alignment: .leadingFirstTextBaseline, horizontalSpacing: 14, verticalSpacing: 10) {
                GridRow {
                    label("Name")
                    TextField("Name", text: $name).labelsHidden().textFieldStyle(.roundedBorder).onSubmit { if canCreate { make() } }
                }
                GridRow {
                    label("System")
                    Picker("System", selection: $system) {
                        ForEach(systems) { one in Text(words(for: one)).tag(one.id) }
                    }
                    .labelsHidden()
                }
                if let picked, let model {
                    Divider().gridCellColumns(2)
                    GridRow {
                        label("Memory")
                        Text("About \(Int((Double(model.memBytes) / 1_073_741_824).rounded())) GB while it runs")
                    }
                    Divider().gridCellColumns(2)
                    GridRow {
                        label("Disk")
                        Text("About \(size(picked.diskBytes)) of \(size(catalog.freeBytes)) free")
                    }
                }
            }
            if let hint { Text(hint).font(.subheadline).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true) }
        }
    }

    private func label(_ text: String) -> some View { Text(text).foregroundStyle(.secondary) }

    private func size(_ bytes: Int) -> String { "\(Int((Double(bytes) / 1_000_000_000).rounded())) GB" }

    private func words(for system: RigCatalog.System) -> String {
        if let bytes = system.downloadBytes { return "\(system.name) · downloads \(bytes.formatted(.byteCount(style: .file)))" }
        return system.platform == .android ? "\(system.name) · already there" : system.name
    }

    // MARK: What is chosen

    private var models: [RigCatalog.Model] { catalog?.models.filter { kind.holds($0) && !$0.systems.isEmpty } ?? [] }
    private var model: RigCatalog.Model? { models.first { $0.id == chosen } }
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
        choose(models.first)
    }

    private func make() {
        guard let model, let picked else { return }
        (isCreating, problem) = (true, nil)
        Task {
            problem = await create(RigNewDevice(model: model.id, system: picked.id, name: trimmed))
            isCreating = false
            if problem == nil { dismiss() }
        }
    }
}

private struct ModelIcon: View {
    let model: RigCatalog.Model
    /// A blue icon would vanish on the selected row's blue.
    @Environment(\.backgroundProminence) private var prominence

    var body: some View {
        Image(systemName: model.family == .tablet ? "ipad" : model.family == .foldable ? "rectangle.split.2x1" : model.platform == .ios ? "iphone" : "smartphone")
            .symbolRenderingMode(.monochrome)
            .font(.system(size: 12))
            .foregroundStyle(prominence == .increased ? .white : model.platform == .ios ? .blue : .green)
            .exactColour()
            .accessibilityHidden(true)
    }
}

/// The shape of what is made, as an outline.
private struct ModelDrawing: View {
    let model: RigCatalog.Model

    var body: some View {
        Group {
            switch model.family {
            case .phone:
                RoundedRectangle(cornerRadius: 15).strokeBorder(.primary, lineWidth: 2).frame(width: 76)
                    .overlay(alignment: .top) {
                        if model.platform == .ios { Capsule().fill(.primary).frame(width: 20, height: 6).padding(.top, 9) } else { camera.padding(.top, 10) }
                    }
            case .foldable:
                RoundedRectangle(cornerRadius: 13).strokeBorder(.primary, lineWidth: 2).frame(width: 150)
                    .overlay { Rectangle().fill(.separator).frame(width: 1).padding(.vertical, 2) }
                    .overlay(alignment: .topTrailing) { camera.padding(.top, 10).padding(.trailing, 35) }
            case .tablet:
                RoundedRectangle(cornerRadius: 12).strokeBorder(.primary, lineWidth: 2)
                    .frame(width: model.platform == .ios ? 116 : 214, height: model.platform == .ios ? 158 : 136)
                    .overlay(alignment: .top) { camera.padding(.top, 6) }
            }
        }
        .accessibilityHidden(true)
    }

    private var camera: some View { Circle().fill(.primary).frame(width: 5, height: 5) }
}

/// A device on its way, or why it did not come.
struct AdditionRow: View {
    let addition: RigAddition
    /// Ends it, or takes a failed one off the list.
    let cancel: () -> Void
    let retry: () -> Void

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: hasFailed ? "exclamationmark.triangle" : addition.platform == .ios ? "iphone" : "smartphone")
                .symbolRenderingMode(.monochrome).foregroundStyle(hasFailed ? .orange : .secondary).exactColour()
                .frame(width: 24).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 3) {
                Text(hasFailed ? "\(addition.name) was not created" : addition.name).fontWeight(.semibold)
                Text(line).font(.subheadline).foregroundStyle(.secondary).monospacedDigit().fixedSize(horizontal: false, vertical: true)
                if !hasFailed { bar.frame(maxWidth: 380).padding(.top, 2) }
            }
            Spacer(minLength: 12)
            if hasFailed {
                RowButton(symbol: "xmark", label: "Remove \(addition.name) from the list", action: cancel)
                Button("Try again", action: retry).buttonBorderShape(.capsule).controlSize(.large)
            } else if addition.phase != .creating {
                Button("Cancel", action: cancel).buttonBorderShape(.capsule).controlSize(.large)
            }
        }
        .padding(.vertical, 10)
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

/// What a delete is asked with, on either Mac.
enum DeleteWords {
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
