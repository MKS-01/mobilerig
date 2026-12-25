import AVFoundation
import MobileRigStream
import SwiftUI

/// The device's picture, and the mouse and keyboard over it.
struct DeviceScreen: NSViewRepresentable {
    let display: AVSampleBufferDisplayLayer
    let pictureSize: CGSize
    let corners: RectangleCornerRadii
    let send: (ControlMessage) -> Void

    func makeNSView(context: Context) -> ScreenView { ScreenView(display: display) }

    func updateNSView(_ view: ScreenView, context: Context) {
        view.send = send
        view.pictureSize = pictureSize
        // A layer has one radius, for the corners it is told to round.
        let radii: [(CACornerMask, Double)] = [
            (.layerMinXMinYCorner, corners.topLeading), (.layerMaxXMinYCorner, corners.topTrailing),
            (.layerMinXMaxYCorner, corners.bottomLeading), (.layerMaxXMaxYCorner, corners.bottomTrailing),
        ]
        let radius = radii.map(\.1).max() ?? 0
        view.layer?.cornerRadius = radius
        view.layer?.maskedCorners = CACornerMask(radii.filter { $0.1 > 0 }.map(\.0))
        view.layer?.masksToBounds = radius > 0
    }
}

final class ScreenView: NSView {
    var send: (ControlMessage) -> Void = { _ in }
    var pictureSize = CGSize.zero

    private let display: AVSampleBufferDisplayLayer
    /// The button went down on the screen: any other drag is not a swipe.
    private var isPressed = false

    init(display: AVSampleBufferDisplayLayer) {
        self.display = display
        super.init(frame: .zero)
        display.videoGravity = .resizeAspect
        display.backgroundColor = .black
        wantsLayer = true
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("not used from a nib") }

    override func makeBackingLayer() -> CALayer { display }

    /// From the top left, as the device counts.
    override var isFlipped: Bool { true }
    override var acceptsFirstResponder: Bool { true }
    /// A drag here is a swipe on the device, never a move of the window.
    override var mouseDownCanMoveWindow: Bool { false }
    /// The first click on a window in the background taps too, as in Simulator.
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        window?.makeFirstResponder(self)
    }

    // MARK: Input

    private func touch(_ event: NSEvent, down: Bool) {
        let point = convert(event.locationInWindow, from: nil)
        guard let at = ScreenGeometry.fraction(of: point, picture: pictureSize, in: bounds) else { return }
        send(.touch(x: at.x, y: at.y, down: down))
    }

    override func mouseDown(with event: NSEvent) {
        window?.makeFirstResponder(self)
        isPressed = true
        touch(event, down: true)
    }

    override func mouseDragged(with event: NSEvent) {
        if isPressed { touch(event, down: true) }
    }

    override func mouseUp(with event: NSEvent) {
        if isPressed { touch(event, down: false) }
        isPressed = false
    }

    override func keyDown(with event: NSEvent) {
        // Shortcuts stay with the Mac.
        guard event.modifierFlags.isDisjoint(with: [.command, .control]),
            let key = DeviceKey.name(keyCode: event.keyCode, characters: event.characters)
        else { return super.keyDown(with: event) }
        send(.key(key))
    }
}
