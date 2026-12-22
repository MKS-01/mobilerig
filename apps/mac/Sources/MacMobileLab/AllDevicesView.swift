import LabStream
import SwiftUI

/// Every device on the rig in a normal window, for when the menu bar icon is hidden.
struct AllDevicesView: View {
    enum Group: String, CaseIterable, Identifiable {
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

    let rig: RigModel
    @State private var group: Group? = .all
    @State private var search = ""

    private var found: [RigDevice] {
        rig.devices.filter {
            (group ?? .all).holds($0) && (search.isEmpty || $0.name.localizedStandardContains(search))
        }
    }

    var body: some View {
        NavigationSplitView {
            List(selection: $group) {
                Section("Devices") {
                    ForEach(Group.allCases) { group in
                        Label(group.rawValue, systemImage: group.symbol)
                            .badge(rig.devices.count(where: group.holds))
                    }
                }
            }
            .navigationSplitViewColumnWidth(min: 170, ideal: 200)
            .safeAreaInset(edge: .bottom) {
                if let capacity = rig.activity?.capacity { RoomMeter(capacity: capacity).padding(16) }
            }
        } detail: {
            // Not a List: it cuts rows to 24 points when they all arrive at once, as on launch.
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 0) {
                    if let message = rig.message { MessageCard(rig: rig, message: message).padding(.bottom, 12) }
                    section("Running", found.filter { $0.state != .off })
                    section("Off", found.filter { $0.state == .off })
                }
                .padding(.horizontal, 20)
                .padding(.vertical, 12)
            }
            .overlay { empty }
            .navigationTitle("All devices")
            .navigationSubtitle([rig.name, rig.linkText].compactMap(\.self).joined(separator: " · "))
        }
        .searchable(text: $search, prompt: "Search")
        .toolbar {
            // The subtitle says how it is linked; this only speaks up when it isn't.
            if rig.isAnswering != true { ToolbarItem { RigState(rig: rig).labelStyle(.titleAndIcon).padding(.horizontal, 8) } }
        }
        .frame(minWidth: 620, minHeight: 360)
        .task { await rig.watch() }
    }

    @ViewBuilder private func section(_ title: String, _ devices: [RigDevice]) -> some View {
        if !devices.isEmpty {
            Section {
                ForEach(devices) { device in
                    DeviceRow(rig: rig, device: device).padding(.vertical, 4)
                    Divider().padding(.leading, 36)
                }
            } header: {
                TabHeading(title).padding(.top, 8).padding(.bottom, 4).accessibilityAddTraits(.isHeader)
            }
        }
    }

    @ViewBuilder private var empty: some View {
        if let problem = rig.problem {
            ContentUnavailableView("Can't connect to \(rig.name)", systemImage: "network.slash", description: Text(problem))
        } else if rig.isAnswering == false {
            ContentUnavailableView(
                "\(rig.name) is not answering", systemImage: "network.slash",
                description: Text("Check that it is awake and connected. This window keeps trying."))
        } else if rig.isAnswering == nil {
            ProgressView("Reaching \(rig.name)")
        } else if found.isEmpty {
            if search.isEmpty {
                ContentUnavailableView("Nothing here", systemImage: (group ?? .all).symbol)
            } else {
                ContentUnavailableView.search(text: search)
            }
        }
    }
}
