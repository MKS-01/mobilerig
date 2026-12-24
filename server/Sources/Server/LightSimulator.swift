// What a light simulator leaves out, and what each simulator was last measured to take.
import Foundation

/// iOS services a light simulator goes without, about half its memory. Kept on purpose:
/// push, StoreKit, HealthKit, calendar, contacts, location and Apple Pay. How it was measured is in docs/PLAN.md.
let unneededServices = [
    // Siri and Apple Intelligence
    "intelligenceflowd", "intelligencecontextd", "assistantd", "suggestd", "siriinferenced", "generativeexperiencesd",
    "corespeechd", "sirittsd", "textunderstandingd", "modelcatalogd", "modelmanagerd",
    "assistant_cdmd", "siriknowledged", "voicebankingd", "spotlightknowledged.updater", "jetpackassetd", "siriactionsd",
    // News, weather, stocks, ads, mail, reminders
    "newsd", "weatherd", "financed", "ap.promotedcontentd", "ap.adprivacyd", "triald", "email.maild", "icloudmailagent",
    "remindd",
    // Home, fitness, watch, car
    "homed", "homeeventsd", "nanotimekitcompaniond", "activitysharingd", "fitcore", "fitnesscoachingd",
    "activityawardsd", "fitnessintelligenced", "sleepd", "nanoregistryd", "carkitd",
    // Screen Time and family
    "ScreenTimeAgent", "FamilyControlsAgent", "ScreenTimeSettingsAgent", "ManagedSettingsAgent", "UsageTrackingAgent",
    "familycircled",
    // Photo analysis, people, games, sync, widgets
    "photoanalysisd", "mediaanalysisd", "geoanalyticsd", "sociallayerd", "peopled", "gamed", "findmy.findmylocated",
    "SafariBookmarksSyncAgent", "WebBookmarks.webbookmarksd", "avatarsd", "navd", "biomesyncd", "communicationtrustd",
    "chronod",
    // Device management, which starts some fourteen helpers minutes later, and other odds and ends
    "remotemanagementd", "finhealthd", "hybridsearchd", "parsec-fbf", "replicatord", "Safari.passwordbreachd",
    "companiond", "safetycheckd", "tipsd", "nanobackupd", "intelligenceplatformd", "knowledgeconstructiond", "relatived",
]

/// The `launchctl` arguments that stop those this iOS has, until the next boot, given its root; nil if none.
/// Only once a boot is done: stopped any earlier, it never ends (docs/PLAN.md).
func stopUnneeded(root: String) -> [String]? {
    // Without a root the paths would be this Mac's own.
    guard root.hasPrefix("/") else { return nil }
    let files = unneededServices.map { "\(root)/System/Library/LaunchDaemons/com.apple.\($0).plist" }
        .filter { FileManager.default.fileExists(atPath: $0) }
    return files.isEmpty ? nil : ["launchctl", "bootout", "user/foreground"] + files
}

/// What a simulator is counted as until it has been measured, a little over what the rig showed (docs/PLAN.md).
let lightBytes = 7 * 1024 * 1024 * 1024
let wholeBytes = 10 * 1024 * 1024 * 1024

/// What each simulator took when last measured, light and with all of iOS, and which way it last booted.
/// Kept in a file, so a restarted mobilerigd still knows.
final class SimulatorNotes: @unchecked Sendable {
    /// Unknown is one that ran before there was a note, or whose services are not stopped yet.
    enum Kind: String, Codable { case light, whole, unknown }
    struct Note: Codable, Equatable {
        var kind = Kind.unknown
        var light: Int?
        var whole: Int?
        var expected: Int { kind == .light ? light ?? lightBytes : whole ?? wholeBytes }
    }

    private let path: String?
    private let lock = NSLock()
    private var notes: [String: Note]

    init(path: String?) {
        self.path = path
        let saved = path.flatMap { FileManager.default.contents(atPath: $0) }
        notes = saved.flatMap { try? JSONDecoder().decode([String: Note].self, from: $0) } ?? [:]
    }

    subscript(udid: String) -> Note { lock.withLock { notes[udid] ?? Note() } }

    func booted(_ udid: String, _ kind: Kind) { change(udid) { $0.kind = kind } }

    /// To the nearest 256 MiB, so the file is written when it matters and not at every reading.
    func measured(_ udid: String, _ bytes: Int) {
        let step = 256 * 1024 * 1024
        let rounded = (bytes + step / 2) / step * step
        // Under 2 GiB is a simulator on its way up or down: noted, it would let one boot too many through.
        guard rounded >= 2 * 1024 * 1024 * 1024 else { return }
        change(udid) {
            switch $0.kind {
            case .light: $0.light = rounded
            case .whole: $0.whole = rounded
            case .unknown: break
            }
        }
    }

    private func change(_ udid: String, _ edit: (inout Note) -> Void) {
        lock.withLock {
            var note = notes[udid] ?? Note()
            edit(&note)
            guard note != notes[udid] else { return }
            notes[udid] = note
            guard let path else { return }
            try? json(notes).write(to: URL(filePath: path), options: .atomic)
        }
    }
}
