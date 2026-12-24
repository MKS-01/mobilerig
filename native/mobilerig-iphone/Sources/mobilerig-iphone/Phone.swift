import CoreDevice
import Foundation
import Negotiator
import PhoneWire

struct Phone {
    struct Failure: Error { let what: String }

    let identifier: UUID

    init(_ identifier: UUID) { self.identifier = identifier }

    func run() async throws {
        let device = try await within(15, "CoreDevice does not list this iPhone.") { try await find() }
        note("found")
        // Kept to the end: it mounts the developer disk image and holds the tunnel up.
        let assertion = try await within(60, "The iPhone did not get ready. Unlock it and check Developer Mode.") {
            try await device.acquireDeviceUsageAssertion(
                withReason: "MobileRig screen",
                options: UsageAssertionOptions(requiredPreparedness: .developerDiskImageServicesEnabled))
        }
        note("ready")
        let phone = try Devicectl.tunnelAddress(of: identifier)
        guard let mac = Tunnel.mac(facing: phone, among: Socket.addresses()) else {
            throw Failure(what: "There is no tunnel to the iPhone.")
        }
        let socket: Socket
        do { socket = try Socket(on: mac, peer: phone) } catch { throw Failure(what: "The tunnel could not be opened.") }
        let screen = try Devicectl.screen(of: identifier)

        guard let negotiator = Negotiator.make(), let offer = Offer.narrowed(negotiator.offer) else {
            throw Failure(what: "This version of macOS writes a screen offer MobileRig does not know.")
        }
        // As Device Hub asks. The iPhone refuses a session ID sent as text (error 9005), and one not told which display
        // often went silent when another program asked for its screen too.
        let options: [String: Any] = [
            DeviceMediaStream.kAVCMediaStreamOptionClientSessionID: UUID(),
            DeviceMediaStream.kVideoStreamDisplayMode: DeviceMediaStream.kVideoStreamDisplayModeByDisplayID,
            DeviceMediaStream.kVideoStreamForDisplayID: 1,
        ]
        let request = DeviceMediaStream.StartRequest(
            timeout: 20, type: .video, direction: .output, negotiatorOffer: offer,
            clientSupportedFeatures: MediaStreamSupportedFeatures.current.rawValue, receiverIP: mac, receiverPort: socket.port,
            options: options.compactMapValues { CodableValue($0) })
        let answer = try await within(25, "The iPhone did not start its screen. Unlock it.") {
            try await device.startMediaStream(with: request)
        }
        guard negotiator.accept(answer.negotiatorAnswer), negotiator.payload == Offer.h264 else {
            throw Failure(what: "The iPhone's answer was not understood.")
        }
        let session = Session(
            payload: negotiator.payload, macSource: negotiator.macSource, phoneSource: negotiator.phoneSource,
            phonePort: answer.connection.sender.port)
        note("started")

        let hands = Hands(on: identifier)
        Thread.detachNewThread {
            while let line = readLine() { Command(line).map(hands.take) }
            Screen.end()
        }
        Screen.run(socket: socket, session: session, size: screen)
        withExtendedLifetime(assertion) {}
    }

    private func find() async throws -> RemoteDevice {
        let manager = DeviceManager.shared
        await manager.awaitFullInitialization()
        // The list fills a moment after the manager is made.
        while true {
            if let device = manager.allDevices().first(where: { $0.deviceIdentifier == identifier }) { return device }
            try await Task.sleep(for: .milliseconds(100))
        }
    }
}

/// CoreDevice's calls can't be cancelled, so one that hangs ends the program: the app starts another.
func within<T>(_ seconds: Int, _ words: String, _ work: () async throws -> T) async throws -> T {
    let watchdog = DispatchWorkItem { die(words) }
    DispatchQueue.global().asyncAfter(deadline: .now() + .seconds(seconds), execute: watchdog)
    defer { watchdog.cancel() }
    return try await work()
}
