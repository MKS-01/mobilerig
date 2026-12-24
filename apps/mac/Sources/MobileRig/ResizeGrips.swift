import SwiftUI

/// A side or a corner of the device: -1 is left or bottom, 1 is right or top.
struct ResizeGrip: Equatable {
    let x: Int
    let y: Int

    var cursor: NSCursor {
        let position: NSCursor.FrameResizePosition = switch (x, y) {
        case (-1, 1): .topLeft
        case (1, 1): .topRight
        case (-1, -1): .bottomLeft
        case (1, -1): .bottomRight
        case (-1, _): .left
        case (1, _): .right
        case (_, 1): .top
        default: .bottom
        }
        return .frameResize(position: position, directions: .all)
    }
}

/// Where the device is taken hold of to resize it. The window's own edge is a few see-through points away from it.
struct ResizeGrips: NSViewRepresentable {
    let device: DeviceBody
    let model: DeviceModel

    func makeNSView(context: Context) -> GripView { GripView() }

    func updateNSView(_ view: GripView, context: Context) {
        (view.device, view.model) = (device, model)
    }
}

final class GripView: NSView {
    /// How far into the body a side reaches; the rest of the frame moves the window.
    private static let depth = 4.0
    private static let corner = 30.0

    var device: DeviceBody?
    weak var model: DeviceModel?
    private var showsCursor = false
    private var isPulling = false

    override var isFlipped: Bool { true }
    override var mouseDownCanMoveWindow: Bool { false }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    func grip(at point: CGPoint) -> ResizeGrip? {
        guard let device, bounds.contains(point) else { return nil }
        let (body, screen) = device.layout(in: bounds.insetBy(dx: WindowChrome.margin, dy: WindowChrome.margin))
        guard body.insetBy(dx: -WindowChrome.margin, dy: -WindowChrome.margin).contains(point) else { return nil }
        // The screen's own corners stay the device's.
        let touch = UnevenRoundedRectangle(cornerRadii: device.cornerClip(screen: screen), style: .circular).path(in: screen)
        guard !touch.contains(point) else { return nil }
        func side(_ value: CGFloat, _ low: CGFloat, _ high: CGFloat, _ reach: CGFloat) -> Int {
            value < low + reach ? -1 : value > high - reach ? 1 : 0
        }
        let (nearX, nearY) = (side(point.x, body.minX, body.maxX, Self.corner), side(point.y, body.minY, body.maxY, Self.corner))
        if nearX != 0, nearY != 0 { return ResizeGrip(x: nearX, y: -nearY) }
        let (x, y) = (side(point.x, body.minX, body.maxX, Self.depth), side(point.y, body.minY, body.maxY, Self.depth))
        return x == 0 && y == 0 ? nil : ResizeGrip(x: x, y: -y)
    }

    /// Everything but the grips belongs to the screen and the body below.
    override func hitTest(_ point: NSPoint) -> NSView? {
        grip(at: convert(point, from: superview)) == nil ? nil : self
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        trackingAreas.forEach(removeTrackingArea)
        addTrackingArea(NSTrackingArea(rect: bounds, options: [.mouseMoved, .mouseEnteredAndExited, .activeAlways], owner: self))
    }

    override func mouseMoved(with event: NSEvent) { point(at: grip(at: convert(event.locationInWindow, from: nil))) }
    override func mouseExited(with event: NSEvent) { point(at: nil) }

    private func point(at grip: ResizeGrip?) {
        guard !isPulling else { return }
        if let grip { grip.cursor.set() } else if showsCursor { NSCursor.arrow.set() }
        showsCursor = grip != nil
    }

    override func mouseDown(with event: NSEvent) {
        guard let grip = grip(at: convert(event.locationInWindow, from: nil)) else { return }
        isPulling = true
        grip.cursor.set()
        model?.chrome?.startPull(grip, at: NSEvent.mouseLocation)
    }

    override func mouseDragged(with event: NSEvent) { model?.chrome?.pull(to: NSEvent.mouseLocation) }

    override func mouseUp(with event: NSEvent) {
        model?.chrome?.endPull()
        isPulling = false
    }
}
