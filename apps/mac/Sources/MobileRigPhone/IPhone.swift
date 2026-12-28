import CryptoKit
import Foundation
import MobileRigShell
import MobileRigStream

/// A real iPhone or iPad this Mac has paired, over Wi-Fi or a cable. Pairing is Apple's, in Device Hub.
public struct IPhone: Sendable, Equatable, Identifiable {
    /// What it is called in logs and lists.
    public let id: String
    public let name: String
    public let os: String?
    /// Why it can't be used now, in words for the person.
    public let problem: String?
    /// CoreDevice's own identifier. Never logged or shown.
    let device: String
    /// What to call it in a sentence.
    var kind: String { name.hasPrefix("iPad") ? "iPad" : "iPhone" }
}

/// Apple's `devicectl`, which comes with Xcode: the list, installs and launches.
public enum Devicectl {
    /// Run by its own path: `xcrun` on a Mac without Xcode puts up a dialog.
    public static func find(_ path: String = "/Library/Developer/PrivateFrameworks/CoreDevice.framework/Versions/A/Resources/bin/devicectl") -> String? {
        FileManager.default.isExecutableFile(atPath: path) ? path : nil
    }

    public static func iPhones(_ tool: String) async throws -> [IPhone] {
        let result = try await Shell.run(tool, ["list", "devices", "--quiet", "--timeout", "20", "--json-output", "-"])
        guard result.ok else { throw Shell.Failure("devicectl failed") }
        return parse(Data(result.out.utf8))
    }

    static func parse(_ json: Data) -> [IPhone] {
        struct Listing: Decodable {
            struct Result: Decodable { let devices: [Each] }
            struct Each: Decodable {
                let entry: Entry?
                init(from decoder: any Decoder) { entry = try? Entry(from: decoder) }
            }
            struct Entry: Decodable {
                struct Connection: Decodable { let pairingState, tunnelState: String? }
                struct Properties: Decodable { let developerModeStatus, osVersionNumber: String? }
                struct Hardware: Decodable { let reality, platform, marketingName: String? }
                let identifier: String
                let connectionProperties: Connection
                let deviceProperties: Properties
                let hardwareProperties: Hardware
            }
            let result: Result
        }
        guard let listing = try? JSONDecoder().decode(Listing.self, from: json) else { return [] }
        return listing.result.devices.compactMap(\.entry).compactMap { entry in
            let (hardware, properties) = (entry.hardwareProperties, entry.deviceProperties)
            // Simulators are listed too, and watches and TVs.
            guard hardware.reality == "physical", hardware.platform == "iOS", entry.connectionProperties.pairingState == "paired",
                UUID(uuidString: entry.identifier) != nil
            else { return nil }
            // Its model, not the name its owner gave it: that one is often a person's.
            let model = String((hardware.marketingName ?? "").filter { $0.isLetter || $0.isNumber || " -()+.".contains($0) }.prefix(40))
            let problem: String? =
                if entry.connectionProperties.tunnelState == "unavailable" { "Not in reach" }
                else if properties.developerModeStatus == "disabled" { "Developer Mode is off" }
                else { nil }
            let id = "iphone-" + SHA256.hash(data: Data(entry.identifier.utf8)).prefix(4).map { String(format: "%02x", $0) }.joined()
            return IPhone(
                id: id, name: model.isEmpty ? "iPhone" : model, os: properties.osVersionNumber.map { "iOS \($0)" },
                problem: problem, device: entry.identifier)
        }
    }

    public static func setAppearance(isDark: Bool, on phone: IPhone, tool: String) async throws -> Bool {
        try await Shell.run(tool, [
            "device", "settings", "appearance", "--device", phone.device, "--quiet", "--timeout", "30", "--mode", isDark ? "dark" : "light",
        ]).ok
    }

    /// False for a name that is not a bundle id's: anything else could read as an option.
    public static func launch(_ appId: String, on phone: IPhone, tool: String) async throws -> Bool {
        guard appId.wholeMatch(of: /[A-Za-z0-9][A-Za-z0-9.\-]*/) != nil else { return false }
        return try await Shell.run(tool, ["device", "process", "launch", "--device", phone.device, "--quiet", "--timeout", "30", appId]).ok
    }

    /// Installs an .app already signed for the phone, and opens it. Nothing is signed here.
    public static func install(_ app: URL, on phone: IPhone, tool: String) async throws -> (ok: Bool, text: String) {
        guard app.pathExtension.lowercased() == "app", let data = try? Data(contentsOf: app.appending(path: "Info.plist")),
            let info = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any]
        else { return (false, "An \(phone.kind) takes an .app built for it.") }
        guard (info["CFBundleSupportedPlatforms"] as? [String])?.contains("iPhoneOS") == true else {
            return (false, "That app is not built for an \(phone.kind). Build it for the device, not a simulator.")
        }
        let installed = try await Shell.run(tool, ["device", "install", "app", "--device", phone.device, "--quiet", "--timeout", "300", app.path])
        // devicectl's own words can name the phone and this Mac's folders.
        let name = app.deletingPathExtension().lastPathComponent
        guard installed.ok else { return (false, "Install failed. Check that the app is signed for this \(phone.kind).") }
        guard let appId = info["CFBundleIdentifier"] as? String, try await launch(appId, on: phone, tool: tool)
        else { return (true, "Installed \(name)") }
        return (true, "Installed and opened \(name)")
    }
}
