import CryptoKit
import Foundation
import MobileRigSetup

/// Pairs an Android phone with this Mac over Wi-Fi: the phone scans `code` under Developer options ›
/// Wireless debugging. The pairing itself is adb's; this finds the phone and hands adb the password.
public struct PhonePairing: Sendable {
    public enum Problem: LocalizedError, Equatable {
        case notScanned, refused, notConnected

        // Never adb's own words: they carry the phone's address and serial.
        public var errorDescription: String? {
            switch self {
            case .notScanned: "No phone scanned the code. Check that it is on the same network as this Mac."
            case .refused: "The phone did not accept the pairing. Show a new code and scan again."
            case .notConnected: "The phone paired but did not connect. Turn Wireless debugging off and on."
            }
        }
    }

    /// What the phone announces itself as once it has scanned, so no other phone is answered.
    let name: String
    private let password: String
    /// The text the QR code holds, in the form Android reads.
    public var code: String { "WIFI:T:ADB;S:\(name);P:\(password);;" }

    public init() {
        (name, password) = ("mobilerig-\(Self.random(bytes: 4))", Self.random(bytes: 8))
    }

    /// Waits for the phone to scan, pairs and connects. `paired` is called between the two: some phones
    /// don't announce themselves until Wireless debugging is switched off and on. Cancelling gives up.
    public func pair(
        adb: String, within limit: Duration = .seconds(120), every pause: Duration = .seconds(1),
        paired: @Sendable (String) async -> Void = { _ in }
    ) async throws -> WirelessPhone {
        let deadline = ContinuousClock.now + limit
        guard let offer = try await Self.find(adb, name: name, type: "_adb-tls-pairing._tcp", until: deadline, every: pause) else {
            throw Problem.notScanned
        }
        // On stdin: an argument would show the password to every process on this Mac.
        let answer = try await Shell.run(adb, ["pair", offer], input: "\(password)\n")
        guard answer.ok, let found = answer.out.firstMatch(of: /Successfully paired to \S+ \[guid=([A-Za-z0-9._\-]{1,64})\]/) else {
            throw Problem.refused
        }
        let guid = String(found.1)
        await paired(WirelessPhone.id(of: guid))
        // adb may have connected by itself, under the name the phone announces.
        let devices = try await Shell.run(adb, ["devices"]).out
        if let serial = Self.serial(in: devices, of: guid) { return WirelessPhone(guid: guid, serial: serial) }
        guard let address = try await Self.find(adb, name: guid, type: "_adb-tls-connect._tcp", until: max(deadline, .now + .seconds(10)), every: pause),
            // adb connect exits 0 also when it fails.
            try await Shell.run(adb, ["connect", address]).out.contains("connected to ")
        else { throw Problem.notConnected }
        return WirelessPhone(guid: guid, serial: address)
    }

    private static func find(
        _ adb: String, name: String, type: String, until deadline: ContinuousClock.Instant, every pause: Duration
    ) async throws -> String? {
        repeat {
            if let address = address(in: try await Shell.run(adb, ["mdns", "services"]).out, name: name, type: type) {
                return address
            }
            try await Task.sleep(for: pause)
        } while ContinuousClock.now < deadline
        return nil
    }

    /// Anyone on the network can announce a service, so only an IPv4 address and port reach adb.
    static func address(in services: String, name: String, type: String) -> String? {
        offers(in: services, type: type).first { $0.name == name }?.address
    }

    static func name(in services: String, at address: String, type: String) -> String? {
        offers(in: services, type: type).first { $0.address == address }?.name
    }

    static func offers(in services: String, type: String) -> [(name: String, address: String)] {
        services.split(whereSeparator: \.isNewline).compactMap { line in
            let words = line.split(separator: "\t").map { $0.trimmingCharacters(in: .whitespaces) }
            guard words.count == 3, words[1] == type || words[1] == "\(type).",
                words[2].wholeMatch(of: /(\d{1,3}\.){3}\d{1,3}:\d{1,5}/) != nil
            else { return nil }
            return (words[0], words[2])
        }
    }

    private static func serial(in devices: String, of guid: String) -> String? {
        for line in devices.split(whereSeparator: \.isNewline) {
            let words = line.split(separator: "\t")
            if words.count == 2, words[1] == "device", words[0].hasPrefix("\(guid).") { return String(words[0]) }
        }
        return nil
    }

    private static func random(bytes: Int) -> String {
        SymmetricKey(size: .init(bitCount: bytes * 8)).withUnsafeBytes { $0.map { String(format: "%02x", $0) }.joined() }
    }
}
