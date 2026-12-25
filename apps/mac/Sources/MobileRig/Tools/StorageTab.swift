import MobileRigTools
import SwiftUI

/// What mobile builds leave on this Mac, and clearing it.
struct StorageTab: View {
    @Environment(StorageModel.self) private var storage
    @Environment(Panel.self) private var panel

    var body: some View {
        Group {
            HStack {
                Text(state).font(.subheadline).foregroundStyle(.secondary).monospacedDigit()
                Spacer()
                if storage.isMeasuring {
                    ProgressView().controlSize(.small).frame(width: 28, height: 28)
                } else {
                    RowButton(symbol: "arrow.clockwise", label: "Refresh", help: "Measure again", action: storage.refresh)
                }
            }
            Divider()
            TabHeading("Shared by all projects")
            if let shared = storage.shared {
                if shared.isEmpty { Text("Nothing to clear.").font(.subheadline).foregroundStyle(.secondary) }
                rows(shared) { symbol($0.id) }
            } else {
                ProgressView().controlSize(.small)
            }
            Divider()
            HStack {
                TabHeading(storage.root.isEmpty ? "Your projects" : "Projects in \(URL(filePath: storage.root).lastPathComponent)")
                Spacer()
                if !storage.root.isEmpty { Button("Change…", action: choose).buttonBorderShape(.capsule).controlSize(.small) }
            }
            if storage.root.isEmpty {
                Text("Choose the folder your projects are in to see what each has built.")
                    .font(.subheadline).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                Button("Choose folder…", action: choose).buttonBorderShape(.capsule)
            } else if let projects = storage.projects {
                if projects.isEmpty { Text("No mobile project there has build files.").font(.subheadline).foregroundStyle(.secondary) }
                rows(projects) { _ in "shippingbox" }
            } else {
                ProgressView().controlSize(.small)
            }
        }
        // For a Mac whose first run ended only now; otherwise the launch has done it.
        .task { storage.start() }
    }

    private var state: String {
        guard let at = storage.measuredAt else { return "Measuring" }
        let time = at.formatted(date: Calendar.current.isDateInToday(at) ? .omitted : .abbreviated, time: .shortened)
        return storage.isMeasuring ? "Measuring again" : "Measured \(time)"
    }

    private func rows(_ caches: [Cache], symbol: @escaping (Cache) -> String) -> some View {
        VStack(spacing: 6) {
            // Largest first, once measured.
            ForEach(caches.sorted { ((storage.sizes[$0.id] ?? nil) ?? -1, $1.name) > ((storage.sizes[$1.id] ?? nil) ?? -1, $0.name) }) { cache in
                PanelRow(symbol: symbol(cache), title: cache.name, detail: size(cache)) {
                    if storage.clearing.contains(cache.id) {
                        ProgressView().controlSize(.small)
                    } else {
                        RowButton(symbol: "trash", label: "Clear \(cache.name)…") { clear(cache) }
                    }
                }
                .help(cache.cost)
            }
        }
    }

    private func size(_ cache: Cache) -> String {
        guard let measured = storage.sizes[cache.id] else { return "Measuring" }
        return measured.map { Int64($0).formatted(.byteCount(style: .file)) } ?? "Size unknown"
    }

    private func symbol(_ id: Cache.ID) -> String {
        switch id {
        case "xcode": "hammer"
        case "support": "iphone"
        case "metro": "bolt.horizontal"
        default: "arrow.down.circle"
        }
    }

    private func choose() {
        guard let folder = AppPicker.projectFolder("Choose the folder your projects are in.") else { return }
        storage.choose(folder)
    }

    private func clear(_ cache: Cache) {
        Task {
            let frees = (storage.sizes[cache.id] ?? nil).map { "This frees \(Int64($0).formatted(.byteCount(style: .file))) and can’t be undone." } ?? "This can’t be undone."
            guard await panel.ask("Clear \(cache.name)?\n\(cache.cost). \(frees)", do: "Clear") else { return }
            if let problem = await storage.clear(cache) { _ = await panel.ask(problem) }
        }
    }
}
