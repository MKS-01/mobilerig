import AppKit
import MobileRigSetup
import UserNotifications

/// Says through macOS that slow work has ended, well or not, with the next step as a button. For a person who went on with
/// something else. A click opens the panel at it.
final class Notices: NSObject, UNUserNotificationCenterDelegate {
    /// What a button does. Its words may name a device, so they come with each notice.
    enum Action: String { case install, open, output, again, boot }

    /// What macOS does with them: not asked about yet, not shown, only listed in Notification Center, or shown as they come.
    enum Leave { case unasked, off, quiet, on }

    static func leave() async -> Leave {
        let settings = await center.notificationSettings()
        switch settings.authorizationStatus {
        case .notDetermined: return .unasked
        case .denied: return .off
        default: return settings.alertSetting == .enabled && settings.alertStyle != .none ? .on : .quiet
        }
    }

    /// Where the person changes it: only they can.
    static func openSettings() {
        let id = Bundle.main.bundleIdentifier ?? ""
        NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.Notifications-Settings.extension?id=\(id)")!)
    }

    /// What a notice is about, kept in it for when it is clicked.
    struct Subject {
        var isHere = false
        var project: String?
        var build: Int?
        var device: String?
    }

    private static var center: UNUserNotificationCenter { .current() }
    private static var categories: [String: UNNotificationCategory] = [:]
    private let panel: Panel
    private let model: (_ isHere: Bool) -> RigModel

    /// Before the app has launched, or a click that starts it is lost.
    init(panel: Panel, model: @escaping (_ isHere: Bool) -> RigModel) {
        (self.panel, self.model) = (panel, model)
        super.init()
        Self.center.delegate = self
    }

    /// When the person starts something slow: they are here to answer, and see why. macOS asks once.
    static func askLeave() {
        Task { _ = try? await center.requestAuthorization(options: [.alert, .sound]) }
    }

    /// One of the same `id` takes the place of the last. Those of one project or of devices fold together.
    static func say(_ title: String, _ body: String, id: String, about subject: Subject, buttons: [(does: Action, title: String)] = []) {
        let note = UNMutableNotificationContent()
        (note.title, note.body, note.sound) = (title, body, .default)
        note.threadIdentifier = subject.project ?? "devices"
        note.userInfo = ["isHere": subject.isHere]
        if let project = subject.project { note.userInfo["project"] = project }
        if let build = subject.build { note.userInfo["build"] = build }
        if let device = subject.device { note.userInfo["device"] = device }
        if !buttons.isEmpty {
            // macOS takes buttons only as a kind of notice it was told of before.
            note.categoryIdentifier = buttons.map { "\($0.does.rawValue):\($0.title)" }.joined(separator: "|")
            if categories[note.categoryIdentifier] == nil {
                categories[note.categoryIdentifier] = UNNotificationCategory(
                    identifier: note.categoryIdentifier, actions: buttons.map { UNNotificationAction(identifier: $0.does.rawValue, title: $0.title) }, intentIdentifiers: [])
                center.setNotificationCategories(Set(categories.values))
            }
        }
        Task { try? await center.add(UNNotificationRequest(identifier: id, content: note, trigger: nil)) }
    }

    /// Not about the page the person is looking at.
    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent note: UNNotification) async -> UNNotificationPresentationOptions {
        let project = note.request.content.userInfo["project"] as? String
        let isSeen = await MainActor.run { project.map { panel.isOpen && panel.page == .project($0) } ?? false }
        return isSeen ? [] : [.banner, .list, .sound]
    }

    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse) async {
        let info = response.notification.request.content.userInfo
        let subject = Subject(
            isHere: info["isHere"] as? Bool ?? false, project: info["project"] as? String, build: info["build"] as? Int, device: info["device"] as? String)
        await act(Action(rawValue: response.actionIdentifier) ?? .open, on: subject)
    }

    private func act(_ action: Action, on subject: Subject) async {
        // A setup is not left for it.
        guard Role.saved == .mac else { return panel.show() }
        let rig = model(subject.isHere)
        switch action {
        case .open: show(subject)
        case .output:
            show(subject)
            panel.output = subject.build
        case .install:
            guard let project = subject.project, let device = subject.device else { return show(subject) }
            // It may have been cleared since, or the app opened by this very click.
            if !rig.builds.contains(where: { $0.id == subject.build }) { await rig.loadProjects() }
            guard let build = rig.builds.first(where: { $0.id == subject.build }) else { return show(subject) }
            let outcome = await rig.install(build, on: device)
            rig.buildNotes[project] = outcome
            Self.say(project, outcome, id: "build-\(build.id)", about: subject)
        case .again:
            guard let project = subject.project else { return }
            if rig.builds.isEmpty { await rig.loadProjects() }
            // Settings files nobody was asked about yet are asked about on its page.
            guard let platform = rig.builds.first(where: { $0.id == subject.build })?.target,
                rig.isDecided(await rig.configChoices(for: project), for: project)
            else { return show(subject) }
            guard let problem = await rig.build(project, for: platform) else { return }
            rig.buildProblem = problem
            Self.say("\(project) isn’t being built", problem, id: "again-\(project)", about: Subject(project: project), buttons: [(.open, "Open")])
        case .boot:
            guard let device = subject.device else { return show(subject) }
            await rig.start(device)
            // Too little memory, or it wants a yes: the panel says so beside the device.
            if rig.message?.avd == device { show(subject) }
        }
    }

    private func show(_ subject: Subject) {
        panel.mac = subject.isHere ? .here : .spare
        if subject.isHere { panel.hereTab = .devices } else if subject.project == nil { panel.tab = .devices }
        panel.show(subject.project.map { .project($0) } ?? .home)
    }
}
