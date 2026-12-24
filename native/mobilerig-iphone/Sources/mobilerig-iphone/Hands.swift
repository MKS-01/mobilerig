import CoreDevice
import Foundation
import PhoneWire

/// Carries out the app's commands on the phone, one at a time and in order, through CoreDevice's input service.
/// The screen works without it.
struct Hands: Sendable {
    private struct Service {
        let digitizer: any HIDDigitizer
        let button: any HIDButton

        /// The device is looked up each time: one from an earlier connection leads nowhere.
        init?(of identifier: UUID) async {
            guard let device = DeviceManager.shared.allDevices().first(where: { $0.deviceIdentifier == identifier }),
                let digitizer = try? await device.getImplementation(for: .hid.digitizer),
                let button = try? await device.getImplementation(for: .hid.button)
            else { return nil }
            (self.digitizer, self.button) = (digitizer, button)
        }

        func perform(_ step: Step) async throws {
            switch step {
            case .finger(let phase, let x, let y):
                let kind: DigitizerEventType =
                    switch phase {
                    case .down: .start
                    case .move: .position
                    case .up: .end
                    }
                try digitizer.send(
                    pointOne: DigitizerPoint(x: x, y: y), pointTwo: nil, eventType: kind, edge: .none, target: .mainScreen)
            case .button(let page, let usage, let isDown):
                try button.sendCustomButton(usagePage: page, usageCode: usage, state: isDown ? .down : .up)
            case .settle:
                digitizer.sendBarrier()
                button.sendBarrier()
            case .pause(let milliseconds):
                try await Task.sleep(for: .milliseconds(milliseconds))
            }
        }
    }

    private let commands: AsyncStream<(Command, ContinuousClock.Instant)>.Continuation

    init(on identifier: UUID) {
        let (stream, commands) = AsyncStream.makeStream(of: (Command, ContinuousClock.Instant).self)
        self.commands = commands
        Task.detached(priority: .high) { await Self.work(through: stream, on: identifier) }
    }

    func take(_ command: Command) { commands.yield((command, .now)) }

    private static func work(through stream: AsyncStream<(Command, ContinuousClock.Instant)>, on identifier: UUID) async {
        var service = await reach(identifier)
        var isDown = false
        for await (command, said) in stream {
            var isLift = false
            if case .touch(let phase, _, _) = command, phase != .down {
                guard isDown else { continue }
                isLift = phase == .up
            }
            // A tap from before the phone could be reached would land on whatever is there now. A finger that is
            // down is always lifted. Looked at before reaching too, or each old one would wait for the phone.
            func isDue() -> Bool { isLift || said.duration(to: .now) < .seconds(1) }
            guard isDue() else { continue }
            if service == nil { service = await reach(identifier) }
            guard let ready = service, isDue() else { continue }
            do {
                for step in command.steps { try await ready.perform(step) }
                if case .touch(let phase, _, _) = command { isDown = phase != .up }
            } catch {
                warn("The iPhone did not take that. Try again.")
                service = nil
            }
        }
    }

    /// The phone offers input a little after its tunnel is up: asked for ever less often, for 10 seconds.
    private static func reach(_ identifier: UUID) async -> Service? {
        let end = ContinuousClock.now + .seconds(10)
        var pause = Duration.milliseconds(100)
        while .now < end {
            if let service = await Service(of: identifier) {
                note("input ready")
                return service
            }
            try? await Task.sleep(for: pause)
            pause = min(pause * 2, .seconds(1))
        }
        warn("The iPhone's screen shows, but it takes no touch or keys.")
        return nil
    }
}
