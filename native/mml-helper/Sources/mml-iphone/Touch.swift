import CoreDevice
import Foundation
import PhoneWire

/// Touch, Home and keys, through Apple's own HID service on the phone. The screen works without it.
final class Touch: @unchecked Sendable {
    private let queue = DispatchQueue(label: "mml.iphone.input", qos: .userInteractive)
    private var digitizer: (any HIDDigitizer)?
    private var button: (any HIDButton)?

    init(_ device: RemoteDevice) {
        Task {
            // Offered a moment after the tunnel is up.
            for _ in 0..<20 {
                do {
                    let digitizer = try await device.getImplementation(for: .hid.digitizer)
                    let button = try await device.getImplementation(for: .hid.button)
                    queue.sync { (self.digitizer, self.button) = (digitizer, button) }
                    return note("input ready")
                } catch {
                    try? await Task.sleep(for: .milliseconds(500))
                }
            }
            note("The iPhone's screen shows, but it takes no touch or keys.")
        }
    }

    func send(_ command: Command) {
        queue.async { self.perform(command) }
    }

    private func perform(_ command: Command) {
        do {
            switch command {
            case .touch(let phase, let x, let y):
                guard let digitizer else { return }
                let type: DigitizerEventType = phase == .down ? .start : phase == .move ? .position : .end
                try digitizer.send(pointOne: CGPoint(x: x, y: y), pointTwo: nil, eventType: type, edge: .none, target: .mainScreen)
                if phase == .up { digitizer.sendBarrier() }
            case .key(let usage, let shift):
                if shift { try press(0x07, 0xE1, .down) }
                try press(0x07, usage, .down)
                try press(0x07, usage, .up)
                if shift { try press(0x07, 0xE1, .up) }
                button?.sendBarrier()
            case .home: try home()
            case .switcher:
                try home()
                Thread.sleep(forTimeInterval: 0.12)
                try home()
            }
        } catch {
            note("The iPhone did not take that.")
        }
    }

    private func home() throws {
        try press(0x0C, 0x40, .down)
        Thread.sleep(forTimeInterval: 0.04)
        try press(0x0C, 0x40, .up)
        button?.sendBarrier()
    }

    private func press(_ page: Int, _ usage: Int, _ state: HIDButtonState) throws {
        try button?.sendCustomButton(usagePage: page, usageCode: usage, state: state)
    }
}
