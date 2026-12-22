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
            case .running: "play.circle"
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
            List(Group.allCases, selection: $group) { group in
                Label(group.rawValue, systemImage: group.symbol)
                    .badge(rig.devices.count(where: group.holds))
            }
            .navigationSplitViewColumnWidth(min: 170, ideal: 200)
            .safeAreaInset(edge: .bottom) {
                if let capacity = rig.activity?.capacity { RoomMeter(capacity: capacity).padding(16) }
            }
        } detail: {
            List {
                if let message = rig.message { MessageCard(rig: rig, message: message).listRowSeparator(.hidden) }
                section("Running", found.filter { $0.state != .off })
                section("Off", found.filter { $0.state == .off })
            }
            .overlay { empty }
            .navigationTitle("All devices")
            .navigationSubtitle(rig.name)
        }
        .searchable(text: $search, prompt: "Search")
        .toolbar { ToolbarItem { RigState(rig: rig).labelStyle(.titleAndIcon).padding(.horizontal, 8) } }
        .frame(minWidth: 620, minHeight: 360)
        .task { await rig.watch() }
    }

    @ViewBuilder private func section(_ title: String, _ devices: [RigDevice]) -> some View {
        if !devices.isEmpty {
            Section(title) { ForEach(devices) { DeviceRow(rig: rig, device: $0) } }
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
