import MobileRigTools
import SwiftUI

/// What builds left on disk. Measuring reads many small files, so it is done once after the app opens and on Refresh,
/// never by opening the page. The last sizes are kept for the next launch.
@Observable
final class StorageModel {
    private struct Kept: Codable {
        var sizes: [Cache.ID: Int]
        var at: Date
    }

    private(set) var shared: [Cache]?
    private(set) var projects: [Cache]?
    /// Nil inside when it could not be read.
    private(set) var sizes: [Cache.ID: Int?] = [:]
    private(set) var measuredAt: Date?
    private(set) var isMeasuring = false
    private(set) var clearing: Set<Cache.ID> = []
    private(set) var root = UserDefaults.standard.string(forKey: "projectsRoot") ?? ""

    @ObservationIgnored private var work: Task<Void, Never>?

    init() {
        guard let data = UserDefaults.standard.data(forKey: "storageSizes"), let kept = try? JSONDecoder().decode(Kept.self, from: data) else { return }
        (sizes, measuredAt) = (kept.sizes.mapValues { $0 }, kept.at)
    }

    /// Once for each launch, whoever asks first.
    func start() {
        if work == nil { measure(quietly: true) }
    }

    func refresh() { measure(quietly: false) }

    func choose(_ folder: URL) {
        (projects, root) = (nil, folder.path(percentEncoded: false))
        UserDefaults.standard.set(root, forKey: "projectsRoot")
        measure(quietly: false)
    }

    /// Nil when it is gone, else why not. Nothing else is measured again for it.
    func clear(_ cache: Cache) async -> String? {
        guard clearing.insert(cache.id).inserted else { return nil }
        defer { clearing.remove(cache.id) }
        var problem: String?
        do { try await Caches.clear(cache, running: await Listeners.now()) } catch { problem = error.localizedDescription }
        let left = cache.folders.contains { FileManager.default.fileExists(atPath: $0.path) }
        sizes[cache.id] = left ? .some(await Caches.size(of: cache)) : nil
        if !left {
            shared?.removeAll { $0.id == cache.id }
            projects?.removeAll { $0.id == cache.id }
        }
        keep()
        return problem
    }

    private func measure(quietly: Bool) {
        work?.cancel()
        isMeasuring = true
        work = Task {
            let found = await Caches.shared()
            guard !Task.isCancelled else { return }
            shared = found
            let mine = root.isEmpty ? [] : await Caches.projects(under: URL(filePath: root))
            guard !Task.isCancelled else { return }
            projects = mine
            // One at a time, so the disk stays free for others.
            for cache in found + mine {
                let size = await Caches.size(of: cache, quietly: quietly)
                guard !Task.isCancelled else { return }
                // It may have been cleared meanwhile.
                if (shared ?? []).contains(cache) || (projects ?? []).contains(cache) { sizes[cache.id] = .some(size) }
            }
            let ids = Set((found + mine).map(\.id))
            sizes = sizes.filter { ids.contains($0.key) }
            (measuredAt, isMeasuring) = (.now, false)
            keep()
        }
    }

    private func keep() {
        guard let measuredAt else { return }
        UserDefaults.standard.set(try? JSONEncoder().encode(Kept(sizes: sizes.compactMapValues(\.self), at: measuredAt)), forKey: "storageSizes")
    }
}
