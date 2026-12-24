import CoreDevice
import Foundation
import PhoneWire

/// Touch, Home and keys, through Apple's own HID service on the phone. The screen works without it.
final class Touch: @unchecked Sendable {
    private let queue = DispatchQueue(label: "mobilerig.iphone.input", qos: .userInteractive)
    private var digitizer: (any HIDDigitizer)?
    private var button: (any HIDButton)?
    private var isConnecting = false
    private let identifier: UUID

    init(_ identifier: UUID) {
        self.identifier = identifier
        queue.async { self.connect() }
    }

    private func connect() {
        guard !isConnecting else { return }
        (isConnecting, digitizer, button) = (true, nil, nil)
        Task {
            // Offered a moment after the tunnel is up.
            for _ in 0..<20 {
                do {
                    // Read again each time: the one held may be from a connection that is gone.
                    guard let device = DeviceManager.shared.allDevices().first(where: { $0.deviceIdentifier == identifier })
                    else { throw CancellationError() }
                    let digitizer = try await device.getImplementation(for: .hid.digitizer)
                    let button = try await device.getImplementation(for: .hid.button)
                    queue.sync { (self.digitizer, self.button, self.isConnecting) = (digitizer, button, false) }
                    return note("input ready")
                } catch {
                    try? await Task.sleep(for: .milliseconds(500))
                }
            }
            queue.sync { self.isConnecting = false }
            warn("The iPhone's screen shows, but it takes no touch or keys.")
        }
    }

    func send(_ command: Command) {
        queue.async { self.perform(command) }
    }

    private func perform(_ command: Command) {
        // A round that failed is tried again at the next tap or key.
        guard digitizer != nil else { return connect() }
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
            warn("The iPhone did not take that. Try again.")
            connect()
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
