import AppKit
import MobileRigSetup
import MobileRigStream
import MobileRigTools
import SwiftUI

/// The apps in droidsim, Google's name for `apksim`: Android on this Mac without an emulator. Each has a window like a device's.
@Observable
final class QuickRunModel {
    struct App: Codable, Identifiable, Equatable {
        let file: URL
        /// The name in its window; its file's until it has run.
        var title: String?
        var id: String { file.path }
        var avd: String { QuickRunModel.mark + QuickRun.instance(of: file.path) }
        var name: String { title ?? file.deletingPathExtension().lastPathComponent }
    }

    struct Run {
        var isShown = false
        var isStopping = false
        var pid: pid_t?
        fileprivate(set) var screen: DroidPictures?
        /// Tells a window that the app started again.
        fileprivate(set) var number = 0
        var memory = 0
        fileprivate var work: Task<Void, Never>?
    }

    private static let most = 3

    private(set) var apps: [App] { didSet { UserDefaults.standard.set(try? JSONEncoder().encode(apps), forKey: "quickRunApps") } }
    private(set) var runs: [App.ID: Run] = [:]
    /// How the last run ended, for those that did not end well.
    private(set) var endings: [App.ID: QuickRun.Ending] = [:]
    private(set) var tools: QuickRun.Tools?
    private let here: RigModel
    /// Google's tool says how far it is only at the end.
    private(set) var isDownloading = false
    var problem: String?
    @ObservationIgnored private var logs: [App.ID: DeviceLog] = [:]
    @ObservationIgnored private var isQuitting = false
    @ObservationIgnored private var started = 0
    /// Stopped only to start again: their windows stay.
    @ObservationIgnored private var restarting: Set<App.ID> = []

    init(here: RigModel) {
        self.here = here
        apps = UserDefaults.standard.data(forKey: "quickRunApps").flatMap { try? JSONDecoder().decode([App].self, from: $0) } ?? []
        here.droidsim = self
    }

    /// An app as the device its window shows.
    func device(_ avd: String) -> RigDevice? {
        apps.first { $0.avd == avd }.map { RigDevice(droidsim: avd, name: $0.name, isRunning: runs[$0.id] != nil) }
    }
    func app(shownAs avd: String) -> App? { apps.first { $0.avd == avd } }
    static let mark = "droidsim-"

    /// Only for someone who builds for Android.
    var isOffered: Bool { tools != nil && (tools != .missing || FileManager.default.fileExists(atPath: "\(AndroidTools.sdk())/platform-tools")) }
    var isReady: Bool { if case .ready = tools { true } else { false } }

    func look() async { if !isDownloading { tools = await QuickRun.tools() } }

    func download() async {
        guard case .toDownload(let cli) = tools, !isDownloading else { return }
        (isDownloading, problem) = (true, nil)
        let why = await QuickRun.download(cli: cli)
        isDownloading = false
        await look()
        if !isReady { problem = "droidsim could not be downloaded. \(why ?? "")" }
    }

    func log(of id: App.ID) -> DeviceLog? { logs[id] }
    func app(_ id: App.ID) -> App? { apps.first { $0.id == id } }

    func run(_ file: URL, erasing: Bool = false) async {
        problem = nil
        guard file.pathExtension.lowercased() == "apk" else { return problem = "droidsim takes an .apk." }
        await look()
        guard case .ready(let cli) = tools else { return problem = "droidsim is no longer there. Get it again." }
        var app = App(file: file)
        if let known = self.app(app.id) { app = known }
        restarting.insert(app.id)
        await stop(app.id)
        restarting.remove(app.id)
        guard runs[app.id] == nil, !isQuitting else { return }
        apps.removeAll { $0.id == app.id }
        apps.insert(app, at: 0)
        for old in apps.dropFirst(Self.most) where runs[old.id] == nil { forget(old.id) }
        let id = app.id, log = DeviceLog(), avd = app.avd
        let screen: DroidPictures
        do { screen = try DroidPictures(hz: NSScreen.main?.maximumFramesPerSecond ?? 60) } catch { return problem = error.localizedDescription }
        let ours = Bundle.main.bundleURL.appending(path: "Contents/Resources/droidsim")
        started += 1
        log.isFollowing = true
        (logs[id], endings[id], runs[id]) = (log, nil, Run(screen: screen, number: started))
        runs[id]?.work = Task {
            let ending = await QuickRun.run(file, cli: cli, ours: ours, on: screen, erasing: erasing) { events, lines in
                // In order: a queue, where tasks of their own might pass each other.
                DispatchQueue.main.async { MainActor.assumeIsolated { self.heard(events, about: id, in: log, lines) } }
            }
            let wasStopped = runs[id]?.isStopping == true
            runs[id] = nil
            log.isFollowing = false
            if !wasStopped, ending != .finished { endings[id] = ending }
            if !restarting.contains(id) { here.closeWindow(of: avd) }
        }
    }

    private func heard(_ events: [QuickRun.Event], about id: App.ID, in log: DeviceLog, _ lines: [LogLine]) {
        log.add(lines)
        for event in events {
            switch event {
            case .title(let title):
                if let at = apps.firstIndex(where: { $0.id == id }), apps[at].title != title { apps[at].title = title }
            case .began(let pid): runs[id]?.pid = pid
            case .shown: runs[id]?.isShown = true
            }
        }
    }

    /// Asks it to close, and ends it when it has not in 3 seconds.
    func stop(_ id: App.ID) async {
        guard let work = runs[id]?.work else { return }
        if runs[id]?.isStopping == false {
            runs[id]?.isStopping = true
            let timer = Task {
                try await Task.sleep(for: .seconds(3))
                work.cancel()
            }
            defer { timer.cancel() }
            if let file = app(id)?.file, runs[id]?.isShown == true, case .ready(let cli) = tools {
                await QuickRun.quit(file, cli: cli)
            } else {
                work.cancel()
            }
            await work.value
        } else {
            await work.value
        }
    }

    /// For quitting: at once, as there are 2 seconds for everything.
    func endAll() async {
        isQuitting = true
        let all = runs.values.compactMap(\.work)
        for id in runs.keys { runs[id]?.isStopping = true }
        for work in all { work.cancel() }
        for work in all { await work.value }
    }

    func forget(_ id: App.ID) {
        guard runs[id] == nil else { return }
        apps.removeAll { $0.id == id }
        (logs[id], endings[id]) = (nil, nil)
    }

    /// While the list shows.
    func watch() async {
        await look()
        while !Task.isCancelled {
            for (id, run) in runs { if let pid = run.pid { runs[id]?.memory = await QuickRun.memory(of: pid) } }
            try? await Task.sleep(for: .seconds(2))
        }
    }
}
