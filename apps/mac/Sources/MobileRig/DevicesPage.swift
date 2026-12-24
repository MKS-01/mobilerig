import MobileRigStream
import SwiftUI

/// Which devices a page lists, whichever Mac they are on.
enum DeviceGroup: String, CaseIterable, Identifiable {
    case all = "All devices", android = "Android", ios = "iOS"
    var id: Self { self }

    var symbol: String {
        switch self {
        case .all: "square.grid.2x2"
        case .android: "smartphone"
        case .ios: "iphone"
        }
    }

    var colour: Color { self == .android ? .green : .blue }

    /// What to say when it holds none.
    var nothing: String {
        switch self {
        case .all: "No devices"
        case .android: "No Android devices"
        case .ios: "No iPhones or iPads"
        }
    }

    /// The same when only this Mac's phones can be listed.
    var noneHere: String {
        switch self {
        case .all: "No phones on this Mac"
        case .android: "No Android phone on this Mac"
        case .ios: "No iPhone or iPad on this Mac"
        }
    }

    func holds(_ device: RigDevice) -> Bool {
        switch self {
        case .all: true
        case .android: device.platform == .android
        case .ios: device.platform == .ios
        }
    }
}

extension RigModel {
    /// Everything that can be listed now: the spare Mac's own while it answers, and this Mac's phones.
    var listed: [RigDevice] { (isSpareAway ? [] : devices) + phones.devices }
}

/// The devices of both Macs: what runs, then your phones, then what is off.
struct DevicesPage: View {
    let rig: RigModel
    let group: DeviceGroup
    let show: (AllDevicesView.Page) -> Void
    @State private var search = ""

    private func found(_ devices: [RigDevice]) -> [RigDevice] {
        devices.filter { group.holds($0) && (search.isEmpty || $0.name.localizedStandardContains(search)) }
    }

    var body: some View {
        // While the spare Mac is away its list is old.
        let theirs = found(rig.isSpareAway ? [] : rig.devices)
        let running = theirs.filter { $0.state != .off }, off = theirs.filter { $0.state == .off }
        let mine = found(rig.phones.devices)
        let adding = rig.isSpareAway ? [] : rig.additions.filter {
            (group == .all || (group == .ios) == ($0.platform == .ios)) && (search.isEmpty || $0.name.localizedStandardContains(search))
        }
        // Only All says there are no phones, and how to get one.
        let asksToPair = group == .all && search.isEmpty && rig.phones.devices.isEmpty && rig.phones.hasLooked
        let hasNone = running.isEmpty && off.isEmpty && mine.isEmpty && adding.isEmpty && !asksToPair && !rig.isReachingSpare
        // With nothing else to show, the empty state takes the middle of the page.
        let isBare = hasNone && !rig.isSpareAway && rig.message == nil
        // Not a List: it cuts rows to 24 points when they all arrive at once, as on launch.
        ScrollView {
            VStack(alignment: .leading, spacing: 26) {
                if let message = rig.message { MessageCard(rig: rig, message: message) }
                if rig.isSpareAway { SpareBanner(rig: rig) }
                if rig.isPaused { PausedNote(rig: rig) }
                if !adding.isEmpty {
                    VStack(alignment: .leading, spacing: 0) {
                        heading("Being added", "On the spare Mac")
                        ForEach(adding) { one in
                            Divider()
                            AdditionRow(addition: one) { Task { await rig.cancel(one) } } retry: { Task { await rig.retry(one) } }
                        }
                    }
                }
                if !running.isEmpty {
                    VStack(alignment: .leading, spacing: 6) {
                        heading("Running")
                        LazyVGrid(columns: [GridItem(.adaptive(minimum: 260), spacing: 20)], alignment: .leading, spacing: 20) {
                            ForEach(running) { DeviceRow(rig: rig, device: $0) }
                        }
                    }
                }
                if !mine.isEmpty || asksToPair { phones(mine, besideRigDevices: !theirs.isEmpty) }
                if !off.isEmpty {
                    VStack(alignment: .leading, spacing: 0) {
                        heading("Off", "On the spare Mac")
                        ForEach(off) { device in
                            Divider()
                            DeviceRow(rig: rig, device: device).padding(.vertical, 3).disabled(rig.isPaused)
                        }
                    }
                }
                if hasNone, !isBare { none.frame(maxWidth: .infinity) }
                if rig.isReachingSpare { ProgressView("Reaching \(rig.title)").controlSize(.small).frame(maxWidth: .infinity) }
                if rig.isSpareAway {
                    VStack(alignment: .leading, spacing: 0) {
                        heading("On the spare Mac", rig.needsUpdate ? "Back once it is updated" : rig.problem != nil ? "Back once this Mac can connect" : "Back when it answers")
                        Divider()
                        Text("Emulators, simulators and builds.").font(.subheadline).foregroundStyle(.secondary).padding(.top, 12)
                    }
                }
            }
            .padding(.horizontal, 24)
            .padding(.vertical, 20)
        }
        // With no rows it is only as wide as its scroll bar, and the message over it would wrap to nothing.
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .overlay { if isBare { none } }
        .searchable(text: $search, prompt: "Search")
        .task { await rig.phones.watch() }
        .alert(
            rig.deleting.map { DeleteWords.title($0.device.name, isRunning: $0.device.state == .running) } ?? "",
            isPresented: Binding(get: { rig.deleting != nil }, set: { if !$0 { rig.deleting = nil } }), presenting: rig.deleting
        ) { asked in
            Button("Delete", role: .destructive) { Task { await rig.delete(asked.device, key: asked.takes.key) } }
            Button("Cancel", role: .cancel) {}
        } message: { asked in
            Text(DeleteWords.line(asked.takes, isRunning: asked.device.state == .running, on: "on the spare Mac"))
        }
    }

    private func phones(_ mine: [RigDevice], besideRigDevices: Bool) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            heading("Your phones", rig.isSpareAway ? "On this Mac. They work without the spare one." : "On this Mac")
            ForEach(mine) { device in
                Divider()
                // The compact row: the large one is for what runs on the spare Mac.
                DeviceRow(rig: rig, device: device, isInPanel: true).padding(.vertical, 6)
            }
            if mine.isEmpty {
                Divider()
                if besideRigDevices {
                    HStack {
                        Text(NoPhones.line).font(.subheadline).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                        Spacer(minLength: 16)
                        PairButtons()
                    }
                    .padding(.top, 10)
                } else {
                    NoPhones().frame(maxWidth: .infinity)
                }
            }
        }
    }

    private func heading(_ title: String, _ words: String? = nil) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Text(title).font(.headline).accessibilityAddTraits(.isHeader)
            if let words { Text(words).font(.subheadline).foregroundStyle(.secondary) }
        }
        .padding(.bottom, 8)
    }

    @ViewBuilder private var none: some View {
        if !search.isEmpty {
            EmptyState(
                title: "No match for “\(search)”", symbol: "magnifyingglass",
                line: rig.isSpareAway ? "Only this Mac’s phones can be searched now." : group == .all ? "Check the spelling." : "Check the spelling, or look in All devices."
            ) {
                Button("Clear search") { search = "" }
            }
        } else if !rig.phones.hasLooked {
            ProgressView("Looking for phones").controlSize(.small)
        } else {
            // While the spare Mac is away it may well have one: speak for this Mac only.
            EmptyState(
                title: rig.isSpareAway ? group.noneHere : group.nothing, symbol: group.symbol,
                line: rig.isSpareAway ? "Only this Mac’s phones can be listed now."
                    : rig.hasRig ? "\(rig.title) lists none, and none is paired with this Mac." : "None is paired with this Mac."
            ) {
                Button("Show all devices") { show(.devices(.all)) }
            }
        }
    }
}
