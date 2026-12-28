import SwiftUI

/// Makes the window nothing but the device: no background, and a title bar and toolbar that show
/// while the pointer is at the top of it, as iPhone Mirroring does. They stay the system's own.
struct WindowChrome: NSViewRepresentable {
    /// Clear space around the body, for its side buttons and its shadow.
    static let margin = 8.0
    /// The narrowest screen whose window still fits the window buttons and the toolbar.
    static let minShortSide = 248.0

    let device: DeviceBody
    let model: DeviceModel
    @Binding var showsBar: Bool

    func makeNSView(context: Context) -> ChromeView {
        let view = ChromeView()
        model.chrome = view
        return view
    }

    func updateNSView(_ view: ChromeView, context: Context) {
        view.onBar = { shown, animated in
            withAnimation(animated ? .easeOut(duration: 0.15) : nil) { showsBar = shown }
        }
        view.device = device
    }
}

final class ChromeView: NSView {
    var onBar: (_ shown: Bool, _ animated: Bool) -> Void = { _, _ in }
    var device: DeviceBody? {
        didSet {
            // A change in the middle of a turn is picked up when the turn ends.
            guard let device, device != oldValue, !isTurning else { return }
            if let oldValue, device.isTurn(of: oldValue) { turn(to: device) } else { fitWindow() }
        }
    }

    private var observers: [NSKeyValueObservation] = []
    private var hiding: Task<Void, Never>?
    private var isPointerNear = false
    private var isTurning = false
    private var fitted = CGRect.zero

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        observers = []
        // By selector: a task that waits for these would hold the closed window, and its picture, for ever.
        for name in [NSWindow.didResizeNotification, NSWindow.didChangeScreenNotification] {
            NotificationCenter.default.removeObserver(self, name: name, object: nil)
        }
        guard let window else { return }
        window.isOpaque = false
        window.backgroundColor = .clear
        window.titlebarSeparatorStyle = .none
        // The system's shadow outlines the whole rectangle; the body casts its own.
        window.hasShadow = false

        // Hidden buttons must never hold the keyboard focus or VoiceOver's cursor.
        observers = [
            window.observe(\.firstResponder) { [weak self] _, _ in
                MainActor.assumeIsolated { self?.updateBar(animated: true) }
            },
            NSWorkspace.shared.observe(\.isVoiceOverEnabled) { [weak self] _, _ in
                Task { @MainActor in self?.updateBar(animated: true) }
            },
        ]
        NotificationCenter.default.addObserver(self, selector: #selector(resized), name: NSWindow.didResizeNotification, object: window)
        NotificationCenter.default.addObserver(self, selector: #selector(changedScreen), name: NSWindow.didChangeScreenNotification, object: window)
        updateBar(animated: false)
        fitWindow()
    }

    /// Zoom and tiling set any shape they like: give the window the device's again.
    @objc private func resized() {
        // Not while it is being set: our own resize ends up here too.
        Task { [weak self] in
            guard let self, let window, !window.inLiveResize, !isTurning, pull == nil, window.frame.size != fitted.size else { return }
            fitWindow()
        }
    }

    /// On a smaller display, or after a change of resolution, it may be taller than the screen.
    @objc private func changedScreen() {
        Task { [weak self] in
            // Not under the pointer: a drag goes on until the button is up.
            while NSEvent.pressedMouseButtons != 0 { try? await Task.sleep(for: .milliseconds(100)) }
            guard let self, let window, !isTurning, let area = window.screen?.visibleFrame.size else { return }
            if window.frame.height > area.height || window.frame.width > area.width { fitWindow() }
        }
    }

    /// Only a backdrop: clicks go to the screen and the body.
    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    // MARK: Showing the bar

    /// The title bar and the top of the device below it.
    private var barZone: CGRect {
        guard let window else { return .zero }
        let height = window.frame.height - window.contentLayoutRect.height + WindowChrome.margin + 32
        return CGRect(x: 0, y: bounds.maxY - height, width: bounds.width, height: height)
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        trackingAreas.forEach(removeTrackingArea)
        addTrackingArea(NSTrackingArea(rect: barZone, options: [.mouseEnteredAndExited, .activeAlways], owner: self))
        // A window that opens or turns under the pointer gets no "entered".
        if let window { pointer(near: barZone.contains(convert(window.mouseLocationOutsideOfEventStream, from: nil))) }
    }

    override func mouseEntered(with event: NSEvent) { pointer(near: true) }
    override func mouseExited(with event: NSEvent) { pointer(near: false) }

    private func pointer(near: Bool) {
        guard near != isPointerNear else { return }
        isPointerNear = near
        hiding?.cancel()
        guard !near else { return updateBar(animated: true) }
        // Long enough to cross the gap between the device and the bar.
        hiding = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(400))
            guard !Task.isCancelled else { return }
            self?.updateBar(animated: true)
        }
    }

    /// The view that holds the window buttons, the title and the toolbar.
    private var bar: NSView? { window?.standardWindowButton(.closeButton)?.superview?.superview }

    private func updateBar(animated: Bool) {
        guard let bar else { return }
        let hasFocus = (window?.firstResponder as? NSView)?.isDescendant(of: bar) ?? false
        let shown = !isTurning && (isPointerNear || hasFocus || NSWorkspace.shared.isVoiceOverEnabled)
        // Not during a SwiftUI update, which this can be called from.
        Task { onBar(shown, animated) }
        NSAnimationContext.runAnimationGroup { context in
            context.duration = animated ? 0.15 : 0
            context.timingFunction = CAMediaTimingFunction(name: .easeOut)
            bar.animator().alphaValue = shown ? 1 : 0
        }
    }

    // MARK: Size

    override func viewDidEndLiveResize() {
        super.viewDidEndLiveResize()
        fitWindow()
    }

    /// What the window needs around the body: the title bar and the margin.
    private var extra: CGSize {
        guard let window else { return .zero }
        return CGSize(
            width: window.frame.width - window.contentLayoutRect.width + 2 * WindowChrome.margin,
            height: window.frame.height - window.contentLayoutRect.height + 2 * WindowChrome.margin)
    }

    /// The menu's Command-plus needs Shift on many keyboards; people press the key without it.
    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        guard event.modifierFlags.intersection([.command, .shift, .option, .control]) == .command,
            event.charactersIgnoringModifiers == "="
        else { return super.performKeyEquivalent(with: event) }
        resize(.bigger)
        return true
    }

    enum Resize { case bigger, smaller, fitScreen }

    func resize(_ change: Resize) {
        guard let device, !isTurning, let screen = window?.screen?.visibleFrame else { return }
        let now = bodySize(of: device, on: screen)
        let longest = switch change {
        case .bigger: max(now.width, now.height) * 1.15
        case .smaller: max(now.width, now.height) / 1.15
        case .fitScreen: max(screen.width, screen.height)
        }
        fitWindow(body: bodySize(of: device, on: screen, longest: longest))
    }

    private var pull: (grip: ResizeGrip, from: CGPoint, frame: CGRect, body: CGSize)?

    func startPull(_ grip: ResizeGrip, at point: CGPoint) {
        guard let window, let device, !isTurning, let screen = window.screen?.visibleFrame else { return }
        pull = (grip, point, window.frame, bodySize(of: device, on: screen))
    }

    /// Follows the pointer with the device's shape kept; the side or corner across from it stays put.
    func pull(to point: CGPoint) {
        guard let window, let device, let pull, !isTurning, let screen = window.screen?.visibleFrame else { return }
        let (x, y) = (pull.grip.x, pull.grip.y)
        let wider = CGFloat(x) * (point.x - pull.from.x) / pull.body.width
        let taller = CGFloat(y) * (point.y - pull.from.y) / pull.body.height
        let scale = max(0.1, 1 + (x != 0 && y != 0 ? (wider + taller) / 2 : wider + taller))
        let body = bodySize(of: device, on: screen, longest: max(pull.body.width, pull.body.height) * scale)
        let size = CGSize(width: body.width + extra.width, height: body.height + extra.height)
        var frame = CGRect(
            x: x > 0 ? pull.frame.minX : x < 0 ? pull.frame.maxX - size.width : pull.frame.midX - size.width / 2,
            y: y > 0 ? pull.frame.minY : pull.frame.maxY - size.height, width: size.width, height: size.height)
        frame.origin.x = min(max(frame.minX, screen.minX), max(screen.minX, screen.maxX - frame.width))
        frame.origin.y = min(max(frame.minY, screen.minY), max(screen.minY, screen.maxY - frame.height))
        window.setFrame(frame, display: true)
        fitted = window.frame
        window.aspectRatio = frame.size
    }

    func endPull() { pull = nil }

    /// The body's size in this window, keeping the longer side the person chose.
    private func bodySize(of device: DeviceBody, on screen: CGRect) -> CGSize {
        guard let area = window?.contentLayoutRect.size else { return .zero }
        return bodySize(of: device, on: screen, longest: max(area.width, area.height) - 2 * WindowChrome.margin)
    }

    private func bodySize(of device: DeviceBody, on screen: CGRect, longest: CGFloat) -> CGSize {
        let room = CGSize(width: min(longest, screen.width - extra.width), height: min(longest, screen.height - extra.height))
        let fits = device.layout(in: CGRect(origin: .zero, size: room)).body.size
        let least = device.size(shortSide: WindowChrome.minShortSide)
        return fits.width < least.width ? least : fits
    }

    /// Gives the window the device's shape. It hangs from its top edge, unless it is to stay
    /// centred on a point.
    private func fitWindow(around center: CGPoint? = nil, body held: CGSize? = nil) {
        guard let window, let device, let screen = window.screen?.visibleFrame else { return }
        let body = held ?? bodySize(of: device, on: screen)
        let size = CGSize(width: body.width + extra.width, height: body.height + extra.height)
        var frame = CGRect(
            x: (center?.x ?? window.frame.midX) - size.width / 2,
            y: center.map { $0.y - body.height / 2 - WindowChrome.margin } ?? window.frame.maxY - size.height,
            width: size.width, height: size.height)
        frame.origin.x = min(max(frame.minX, screen.minX), max(screen.minX, screen.maxX - frame.width))
        frame.origin.y = min(max(frame.minY, screen.minY), max(screen.minY, screen.maxY - frame.height))
        window.setFrame(frame, display: true)
        fitted = window.frame // rounded to whole points
        // Close enough while the edge is dragged; the exact shape follows when it is let go.
        window.aspectRatio = frame.size
    }

    // MARK: Turning

    private static let turnSeconds = 0.25

    /// Turns the body to its new side, as the device in your hand would. The picture is already the
    /// new one, and the window server does the turning: no frame of the stream waits for it.
    private func turn(to device: DeviceBody) {
        guard let window, window.isVisible, !isTurning, !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion,
            let screen = window.screen?.visibleFrame, let layer = window.contentView?.layer
        else { return fitWindow() }
        let area = window.contentLayoutRect
        let center = window.convertPoint(toScreen: CGPoint(x: area.midX, y: area.midY))

        // Room for the body at every angle.
        let body = bodySize(of: device, on: screen)
        let side = hypot(body.width, body.height)
        isTurning = true
        updateBar(animated: false)
        window.resizeIncrements = CGSize(width: 1, height: 1) // drops the aspect ratio
        window.setFrame(
            CGRect(
                x: center.x - side / 2 - WindowChrome.margin, y: center.y - side / 2 - WindowChrome.margin,
                width: side + extra.width, height: side + extra.height),
            display: true)

        let middle = window.contentLayoutRect
        let pivot = layer.isGeometryFlipped || window.contentView?.isFlipped == true
            ? CGPoint(x: middle.midX, y: layer.bounds.height - middle.midY) : CGPoint(x: middle.midX, y: middle.midY)
        // The roomier window draws the body larger: hold it at the size it had.
        let scale = body.width / device.layout(in: CGRect(x: 0, y: 0, width: side, height: side)).body.width
        let clockwise = window.contentView?.isFlipped == true ? 1.0 : -1.0
        // Its top goes to the left on the way to landscape, and back up on the way to portrait.
        let start = (device.isOnItsSide ? 1 : -1) * clockwise * Double.pi / 2
        let steps = 20
        let turning = CAKeyframeAnimation(keyPath: "transform")
        turning.values = (0...steps).map { step in
            let left = pow(1 - Double(step) / Double(steps), 3) // ease out
            var transform = CATransform3DMakeTranslation(pivot.x, pivot.y, 0)
            transform = CATransform3DRotate(transform, start * left, 0, 0, 1)
            transform = CATransform3DScale(transform, scale, scale, 1)
            return CATransform3DTranslate(transform, -pivot.x, -pivot.y, 0)
        }
        turning.duration = Self.turnSeconds
        turning.fillMode = .forwards // until the window has its own size back
        turning.isRemovedOnCompletion = false
        layer.add(turning, forKey: "turn")
        Task {
            try? await Task.sleep(for: .seconds(Self.turnSeconds))
            isTurning = false
            // Not the window's size now: it was made roomier for the turn.
            let side = max(body.width, body.height)
            let held = self.device?.layout(in: CGRect(x: 0, y: 0, width: side, height: side)).body.size
            fitWindow(around: center, body: held)
            layer.removeAnimation(forKey: "turn")
            updateBar(animated: true)
        }
    }
}
