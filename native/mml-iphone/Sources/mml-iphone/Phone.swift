import CoreDevice
import Foundation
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
                withReason: "mac-mobile-lab screen",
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

        let offer = Offer(receiver: .random(in: 1 ... .max), model: sysctl("hw.model"), build: sysctl("kern.osversion"))
        let request = try JSONDecoder().decode(
            DeviceMediaStream.StartRequest.self,
            from: Session.startRequest(offer: offer.bytes, host: mac, port: socket.port))
        let answer = try await within(25, "The iPhone did not start its screen. Unlock it.") {
            try JSONEncoder().encode(try await device.startMediaStream(with: request))
        }
        guard let session = Session(answer: answer) else { throw Failure(what: "The iPhone's answer was not understood.") }
        note("started")

        let touch = Touch(identifier)
        Thread.detachNewThread {
            while let line = readLine() { Command(line).map(touch.send) }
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

    private func sysctl(_ name: String) -> String {
        var size = 0
        guard sysctlbyname(name, nil, &size, nil, 0) == 0, size > 0 else { return "" }
        var bytes = [CChar](repeating: 0, count: size)
        sysctlbyname(name, &bytes, &size, nil, 0)
        return String(decoding: bytes.prefix { $0 != 0 }.map { UInt8(bitPattern: $0) }, as: UTF8.self)
    }
}

/// CoreDevice's calls can't be cancelled, so one that hangs ends the program: the app starts another.
func within<T>(_ seconds: Int, _ words: String, _ work: () async throws -> T) async throws -> T {
    let watchdog = DispatchWorkItem { die(words) }
    DispatchQueue.global().asyncAfter(deadline: .now() + .seconds(seconds), execute: watchdog)
    defer { watchdog.cancel() }
    return try await work()
}
