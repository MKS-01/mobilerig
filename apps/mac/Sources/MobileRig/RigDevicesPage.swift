import MobileRigSetup
import MobileRigStream
import SwiftUI

/// The devices of the rig, on the rig: what they take, to make room.
@Observable
final class RigDeviceList {
    /// Nil until it is first known.
    var items: [RigDevices.Item]?
    var problem: String?
    var adding: RigAddition?
    var deleting: RigDevices.Item?
    var busy: Set<String> = []
    var freeBytes = 0

    @ObservationIgnored private let looks: Bool
    init(looks: Bool = true) { self.looks = looks }

    var bytes: Int { items?.reduce(0) { $0 + ($1.belongings.bytes ?? 0) } ?? 0 }

    func look() async {
        guard looks else { return }
        do {
            // Largest first: this page is for making room.
            items = try await RigDevices.list().sorted { ($0.belongings.bytes ?? 0, $1.device.name) > ($1.belongings.bytes ?? 0, $0.device.name) }
        } catch { if items == nil { problem = error.localizedDescription } }
        let system = try? FileManager.default.attributesOfFileSystem(forPath: "/var")
        freeBytes = (system?[.systemFreeSize] as? Int) ?? 0
    }

    func catalog() async -> (catalog: RigCatalog?, problem: String?) {
        do { return (try await RigDevices.catalog(), nil) } catch { return (nil, error.localizedDescription) }
    }

    func add(_ new: RigNewDevice) {
        guard adding == nil || adding?.phase == .failed else { return }
        adding = Self.addition(new, .creating)
        wasCanceled = false
        Task {
            do {
                try await RigDevices.add(new) { done, total in
                    Task { @MainActor in if self.adding != nil { self.adding = Self.addition(new, .downloading, done, total) } }
                }
                adding = nil
            } catch { adding = wasCanceled ? nil : Self.addition(new, .failed, error: error.localizedDescription) }
            await look()
        }
    }

    @ObservationIgnored private var wasCanceled = false

    private static func addition(
        _ new: RigNewDevice, _ phase: RigAddition.Phase, _ done: Int? = nil, _ total: Int? = nil, error: String? = nil
    ) -> RigAddition {
        RigAddition(
            id: 0, name: new.name, platform: new.system.hasPrefix("android-") ? .android : .ios, model: new.model, system: new.system,
            phase: phase, doneBytes: done, totalBytes: total, error: error)
    }

    func cancel() async {
        guard adding?.phase != .failed else { return adding = nil }
        wasCanceled = true
        await RigDevices.cancelAdding()
    }

    func delete(_ item: RigDevices.Item) async {
        guard busy.insert(item.id).inserted else { return }
        defer { busy.remove(item.id) }
        problem = nil
        do { try await RigDevices.delete(item) } catch { problem = error.localizedDescription }
        await look()
    }
}

struct RigDevicesPage: View {
    let model: RigFirstRun
    let list: RigDeviceList
    let back: () -> Void
    @State private var isAdding = false

    var body: some View {
        if isAdding {
            NewDevicePages(place: "on this Mac", taken: (list.items ?? []).map(\.device.name), back: { isAdding = false }) {
            } load: {
                await list.catalog()
            } create: { new in
                list.add(new)
                isAdding = false
                return nil
            }
        } else {
            devices
        }
    }

    private var devices: some View {
        PanelPage(title: "Devices", detail: words, back: back) {
            RowButton(symbol: "plus", label: "New device") { isAdding = true }
                .disabled(model.isPaused || (list.adding != nil && list.adding?.phase != .failed))
        } fixed: {
            if model.isPaused {
                Label("This rig is paused. Resume it to add or delete devices.", systemImage: "pause.circle")
                    .font(.subheadline).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            if let problem = list.problem { PanelCard(text: problem) { Button("OK") { list.problem = nil } } }
            if let item = list.deleting {
                DeleteCard(name: item.device.name, takes: item.belongings, isRunning: item.device.state == .running, place: "on this Mac") {
                    list.deleting = nil
                    Task { await list.delete(item) }
                } cancel: { list.deleting = nil }
            }
        } content: {
            if let adding = list.adding {
                AdditionRow(addition: adding) { Task { await list.cancel() } } retry: {
                    list.add(.init(model: adding.model, system: adding.system, name: adding.name))
                }
                Divider()
            }
            if list.items == nil, list.problem == nil { ProgressView().controlSize(.small).frame(maxWidth: .infinity) }
            if list.items?.isEmpty == true, list.adding == nil {
                PanelSign(title: "No devices yet", line: "Make one here or on your other Mac.", symbol: "smartphone", colour: .secondary)
            }
            ForEach(list.items ?? []) { row($0) }
        } foot: {
            if list.freeBytes > 0 {
                Text("\(list.freeBytes.formatted(.byteCount(style: .file, allowedUnits: .gb))) free").foregroundStyle(.secondary).monospacedDigit()
            }
        }
        .task {
            while !Task.isCancelled {
                await list.look()
                try? await Task.sleep(for: .seconds(5))
            }
        }
    }

    private var words: String {
        guard let items = list.items else { return "What is on this Mac" }
        return "\(items.count) on this Mac · \(list.bytes.formatted(.byteCount(style: .file)))"
    }

    private func row(_ item: RigDevices.Item) -> some View {
        let device = item.device
        return HStack(spacing: 12) {
            Image(systemName: device.isTablet ? "ipad" : device.platform == .ios ? "iphone" : "smartphone")
                .symbolRenderingMode(.monochrome).foregroundStyle(device.platform == .ios ? .blue : .green).exactColour()
                .frame(width: 24).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 1) {
                Text(device.name).fontWeight(.semibold)
                Text([
                    device.system, device.state == .off ? nil : device.state == .running ? "running" : "busy",
                    item.belongings.bytes?.formatted(.byteCount(style: .file)) ?? "size unknown",
                ].compactMap(\.self).joined(separator: " · "))
                    .font(.subheadline).foregroundStyle(.secondary).monospacedDigit()
            }
            Spacer(minLength: 8)
            if list.busy.contains(item.id) {
                ProgressView().controlSize(.small).frame(width: 28)
            } else {
                RowButton(symbol: "trash", label: "Delete \(device.name)…") { list.deleting = item }
                    .disabled(model.isPaused || device.state == .booting || device.state == .stopping)
            }
        }
        .lineLimit(1)
        .frame(minHeight: 40)
        .accessibilityElement(children: .contain)
    }
}
