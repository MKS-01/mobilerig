import AppKit
import MobileRigSetup
import SwiftUI

/// The menu bar icon and the panel under it, which is the whole app but for the device and log windows.
/// Not a `MenuBarExtra`: that one can't open by itself, stay open, or outlive a file picker.
@Observable
final class Panel: NSObject {
    /// Where the Mac you work on is in the panel. The first run and the spare Mac have pages of their own.
    enum Page: Equatable {
        case home, add, addPhone, phone, settings, setup, activity
        case project(String)
        /// A folder chosen as a project: its commands are written or read here before it is sent.
        case adding(URL)
    }

    enum Tab: String {
        case devices = "Devices", builds = "Builds", rig = "Rig", ports = "Ports", storage = "Storage"
        static func all(_ place: RigModel.Place) -> [Tab] { place == .here ? [.devices, .ports, .storage] : [.devices, .builds, .rig] }
    }

    /// Asked on whatever page shows, for work that goes on across pages.
    struct Question {
        let text: String
        /// Nil for news, which only gets an OK.
        let action: String?
        fileprivate let reply: CheckedContinuation<Bool, Never>
    }

    var page = Page.home
    /// A build whose output is to be opened: only a view can open a window.
    var output: Int?
    /// What was picked on the first page, until setup saves it. Here, as closing the panel must not forget it.
    var picked: Role?
    /// The person said there is a spare Mac, so the next question is which of the two this is.
    var hasSpare = false
    /// Back was pressed: the first page shows, whatever was started here before.
    var asksAgain = false
    private(set) var question: Question?
    /// The Mac the home page is about. Only a choice once a spare Mac is paired.
    var mac: RigModel.Place = UserDefaults.standard.bool(forKey: "showsThisMac") ? .here : .spare {
        didSet { UserDefaults.standard.set(mac == .here, forKey: "showsThisMac") }
    }
    /// The spare Mac's tab, and this one's.
    var tab = Tab.devices
    var hereTab = Tab.devices
    var isPinned = false
    /// The pages are only there while it is: their polling ends with them.
    private(set) var isOpen = false
    /// Pages that need the person elsewhere for a moment, such as at the other Mac.
    @ObservationIgnored fileprivate var holds = 0

    @ObservationIgnored private static weak var current: Panel?
    @ObservationIgnored private var item: NSStatusItem?
    @ObservationIgnored private var window: PanelWindow?
    @ObservationIgnored private var clicks: Any?
    @ObservationIgnored private let glass = NSGlassEffectView()
    /// Where it hangs from, kept while it is open: a pinned panel must not follow the person to another display.
    @ObservationIgnored private var hook: (screen: NSScreen, x: CGFloat)?
    /// The tallest a page may be on that screen.
    private(set) var room: CGFloat = 720
    @ObservationIgnored private var isPlacing = false
    @ObservationIgnored private var closedAt = Date.distantPast
    @ObservationIgnored private var size = CGSize(width: PanelPage.width, height: 200)

    func install(_ content: some View) {
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        item.button?.image = Self.icon
        item.button?.target = self
        item.button?.action = #selector(pressed)
        item.button?.sendAction(on: [.leftMouseDown, .rightMouseDown])
        self.item = item

        let window = PanelWindow(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: true)
        window.title = "MobileRig"
        // The glass casts its own shadow; the window's would draw a second outline around that.
        (window.isOpaque, window.backgroundColor, window.hasShadow) = (false, .clear, false)
        (window.level, window.hidesOnDeactivate, window.isReleasedWhenClosed) = (.floating, false, false)
        window.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        window.delegate = self
        // Esc is no stronger than a click elsewhere: a pairing must not end by it.
        NotificationCenter.default.addObserver(self, selector: #selector(screensChanged), name: NSApplication.didChangeScreenParametersNotification, object: nil)
        window.onCancel = { [weak self] in self?.leave() }
        let host = NSHostingView(rootView: PanelRoot(panel: self, content: content))
        host.sizingOptions = []
        (glass.cornerRadius, glass.contentView) = (18, host)
        window.contentView = PanelBackdrop()
        window.contentView?.addSubview(glass)
        self.window = window
        Self.current = self
    }

    // MARK: Opening and closing

    /// At launch macOS puts the icon in its place a moment later; until then the panel would open at the left.
    func showOncePlaced() {
        Task {
            for _ in 0..<50 where iconFrame == nil { try? await Task.sleep(for: .milliseconds(20)) }
            show()
        }
    }

    func show(_ page: Page? = nil) {
        if let page { self.page = page }
        guard let window else { return }
        if !isOpen { hang() }
        isOpen = true
        place()
        window.makeKeyAndOrderFront(nil)
        lightIcon()
        guard clicks == nil else { return }
        // Clicks in other apps: losing the keyboard does not always follow.
        clicks = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self] _ in self?.leave() }
    }

    /// Closing the panel is a no.
    func ask(_ text: String, do action: String? = nil) async -> Bool {
        answer(false)
        return await withCheckedContinuation {
            question = Question(text: text, action: action, reply: $0)
            // It may have been closed while the work went on.
            show()
        }
    }

    func answer(_ yes: Bool) {
        let reply = question?.reply
        question = nil
        reply?.resume(returning: yes)
    }

    func close() {
        guard isOpen else { return }
        answer(false)
        (isOpen, closedAt) = (false, .now)
        window?.orderOut(nil)
        lightIcon()
        if let clicks { NSEvent.removeMonitor(clicks) }
        clicks = nil
        switch page {
        case .add, .addPhone, .phone, .settings, .activity: page = .home
        // Kept for when the person is back from their agent.
        case .home, .project, .setup, .adding: break
        }
    }

    /// To pairing a spare Mac with the Mac you work on, which this one is known to be.
    func setUpSpare() { (picked, page) = (.mac, .setup) }

    /// The person went elsewhere: it closes, unless something keeps it.
    private func leave() {
        guard !isPinned, holds == 0, NSApp.modalWindow == nil else { return }
        close()
    }

    /// Runs one of macOS's own pickers, with this app in front of the others.
    static func ask<Answer>(_ question: () -> Answer) -> Answer {
        let panel = current, hadKeyboard = panel?.window?.isKeyWindow == true
        panel?.holds += 1
        defer {
            if hadKeyboard, panel?.isOpen == true { panel?.window?.makeKey() }
            // The panel hears that it lost the keyboard only after the picker has gone.
            Task {
                try? await Task.sleep(for: .milliseconds(300))
                panel?.holds -= 1
            }
        }
        NSApp.activate()
        return question()
    }

    @objc private func pressed() {
        if NSApp.currentEvent?.type == .rightMouseDown || NSApp.currentEvent?.modifierFlags.contains(.control) == true { return showMenu() }
        // The same press may just have closed it, by taking the keyboard from it.
        if isOpen { close() } else if closedAt.timeIntervalSinceNow < -0.3 { show() }
    }

    /// Reachable from every page, also in the middle of the first run.
    private func showMenu() {
        guard let button = item?.button else { return }
        let menu = NSMenu()
        menu.addItem(withTitle: AppVersion.short, action: nil, keyEquivalent: "")
        menu.addItem(withTitle: "Quit MobileRig", action: #selector(NSApplication.terminate), keyEquivalent: "")
        menu.popUp(positioning: nil, at: CGPoint(x: 0, y: button.bounds.maxY + 6), in: button)
    }

    // MARK: Place

    /// The content's own size, which the glass follows.
    fileprivate func fit(_ size: CGSize) {
        guard size.width > 0, size.height > 0, size != self.size else { return }
        self.size = size
        // Not at once: this comes from inside a layout pass.
        guard !isPlacing else { return }
        isPlacing = true
        Task {
            isPlacing = false
            if isOpen { place() }
        }
    }

    /// Hangs from the icon, or from the corner of the screen when macOS or a full menu bar hides that.
    /// The window is as large as any page here and stays so: resized while open, it showed its content shifted.
    private func hang() {
        let icon = iconFrame, mouse = NSEvent.mouseLocation
        // Every display has the icon, and the press says which one is meant.
        let pressed = NSApp.currentEvent?.type == .leftMouseDown ? NSScreen.screens.first { NSMouseInRect(mouse, $0.frame, false) } : nil
        guard let screen = pressed ?? icon.flatMap({ frame in NSScreen.screens.first { $0.frame.intersects(frame) } }) ?? NSScreen.main else { return }
        let x = icon.flatMap { screen.frame.intersects($0) ? $0.midX : nil } ?? (pressed == nil ? screen.visibleFrame.maxX : mouse.x)
        hook = (screen, x)
        let area = screen.visibleFrame
        room = Self.room(in: area.height)
        let glass = CGRect(x: Self.x(x, PanelPage.width, in: area), y: area.maxY - 6 - room, width: PanelPage.width, height: room)
        // Not above: that is the menu bar.
        window?.setFrame(
            CGRect(x: glass.minX - Self.shadow, y: glass.minY - Self.shadow, width: glass.width + 2 * Self.shadow, height: glass.height + Self.shadow),
            display: false)
    }

    /// Room around the glass for its shadow.
    private static let shadow: CGFloat = 40

    /// Longer lists on a large display, but never its full height.
    static func room(in height: CGFloat) -> CGFloat { min(height - 24, max(720, height * 0.7)).rounded() }

    private static func x(_ middle: CGFloat, _ width: CGFloat, in area: CGRect) -> CGFloat {
        min(max(middle - width / 2, area.minX + 8), area.maxX - width - 8).rounded()
    }

    private func place() {
        guard let window, let hook else { return }
        let height = min(size.height, room)
        glass.frame = CGRect(
            x: Self.x(hook.x, size.width, in: hook.screen.visibleFrame) - window.frame.minX, y: window.frame.height - height, width: size.width, height: height)
        window.displayIfNeeded()
    }

    /// A display was plugged in, taken away or given another resolution.
    @objc private func screensChanged() {
        guard isOpen else { return }
        hang()
        place()
    }

    private var iconFrame: CGRect? {
        guard let item, item.isVisible, let button = item.button, let window = button.window else { return nil }
        let frame = window.convertToScreen(button.convert(button.bounds, to: nil))
        // A new icon starts at the bottom left of the screen, and a hidden one is on none.
        return NSScreen.screens.contains { $0.frame.contains(CGPoint(x: frame.midX, y: frame.midY)) && frame.maxY > $0.frame.maxY - 60 } ? frame : nil
    }

    private func lightIcon() {
        // After the press, which puts its own light out.
        Task { item?.button?.highlight(isOpen) }
    }

    private static let icon: NSImage = {
        let icon = Bundle.main.image(forResource: "MenuBarIcon") ?? NSImage(systemSymbolName: "macbook.and.iphone", accessibilityDescription: nil)!
        icon.isTemplate = true
        icon.accessibilityDescription = "MobileRig"
        return icon
    }()
}

extension Panel: NSWindowDelegate {
    func windowDidResignKey(_ notification: Notification) {
        // Asked a moment later: a file picker is only then known to be up.
        Task { if window?.isKeyWindow != true { leave() } }
    }
}

/// The clear part around the glass. Clicks there go to what is behind.
private final class PanelBackdrop: NSView {
    override func hitTest(_ point: NSPoint) -> NSView? {
        let hit = super.hitTest(point)
        return hit === self ? nil : hit
    }
}

private final class PanelWindow: NSPanel {
    var onCancel: () -> Void = {}
    /// Without a title bar it would take no typing.
    override var canBecomeKey: Bool { true }
    override func cancelOperation(_ sender: Any?) { onCancel() }
}

private struct PanelRoot<Content: View>: View {
    let panel: Panel
    let content: Content

    var body: some View {
        Group { if panel.isOpen { content } }
            .fixedSize()
            .onGeometryChange(for: CGSize.self) { $0.size } action: { panel.fit($0) }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
            .environment(panel)
    }
}

private struct HoldsPanel: ViewModifier {
    @Environment(Panel.self) private var panel

    func body(content: Content) -> some View {
        content.onAppear { panel.holds += 1 }.onDisappear { panel.holds -= 1 }
    }
}

extension View {
    /// Keeps the panel open while this shows, pinned or not.
    func holdsPanel() -> some View { modifier(HoldsPanel()) }
}
