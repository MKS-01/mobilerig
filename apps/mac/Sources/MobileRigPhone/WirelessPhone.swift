import CryptoKit
import Foundation
import MobileRigSetup

/// A phone this Mac reaches over Wi-Fi.
public struct WirelessPhone: Sendable, Equatable, Identifiable {
    /// What it is called in logs and lists: its own name holds its serial number.
    public let id: String
    public internal(set) var name = "Android phone"
    public internal(set) var api: Int?
    /// What `adb -s` takes. Never logged or shown.
    let serial: String

    init(guid: String, serial: String) {
        id = Self.id(of: guid)
        self.serial = serial
    }

    static func id(of guid: String) -> String {
        "wifi-" + SHA256.hash(data: Data(guid.utf8)).prefix(4).map { String(format: "%02x", $0) }.joined()
    }
}

public enum Adb {
    /// The `adb` already on this Mac, from Android Studio or Homebrew; nil if there is none.
    public static func find(
        environment: [String: String] = ProcessInfo.processInfo.environment, home: URL = .homeDirectory,
        others: [String] = ["/opt/homebrew/bin/adb", "/usr/local/bin/adb"]
    ) -> String? {
        let sdks = [environment["ANDROID_HOME"], home.appending(path: "Library/Android/sdk").path].compactMap { $0 }
        return (sdks.map { "\($0)/platform-tools/adb" } + others).first { FileManager.default.isExecutableFile(atPath: $0) }
    }

    /// The phones connected over Wi-Fi now. `known` ones are not asked for their names again.
    public static func phones(_ adb: String, known: [WirelessPhone] = []) async throws -> [WirelessPhone] {
        let listed = try await ask(adb, ["devices"])
        var services: String?
        var found: [WirelessPhone] = []
        // Tabs, not spaces: a second phone's service name can have one ("… (2)").
        for line in listed.split(whereSeparator: \.isNewline) {
            let words = line.split(separator: "\t")
            guard words.count == 2, words[1] == "device" else { continue }
            let serial = String(words[0])
            let guid: String
            if let end = serial.range(of: "._adb-tls-connect._tcp") {
                guid = String(serial[..<end.lowerBound])
            } else if serial.contains(":") {
                if services == nil { services = try await ask(adb, ["mdns", "services"]) }
                // Connected by address: only one that announces itself as a Wi-Fi debugging phone is ours.
                guard let name = PhonePairing.name(in: services!, at: serial, type: "_adb-tls-connect._tcp") else { continue }
                guid = name
            } else {
                continue // a cable or an emulator
            }
            var phone = WirelessPhone(guid: guid, serial: serial)
            guard !found.contains(where: { $0.id == phone.id }) else { continue }
            // Asked again until it has answered once.
            if let before = known.first(where: { $0.id == phone.id && $0.api != nil }) {
                (phone.name, phone.api) = (before.name, before.api)
            } else {
                let said = try await ask(adb, ["-s", serial, "shell", "getprop ro.product.model; getprop ro.build.version.sdk"])
                    .split(whereSeparator: \.isNewline).map(String.init)
                if said.count == 2 {
                    let name = String(said[0].filter { $0.isLetter || $0.isNumber || " -_()+.".contains($0) }.prefix(40))
                    if !name.isEmpty { phone.name = name }
                    phone.api = Int(said[1].trimmingCharacters(in: .whitespaces))
                }
            }
            found.append(phone)
        }
        return found
    }

    /// One hung phone must not stop the list: cancelling ends the tool.
    private static func ask(_ adb: String, _ arguments: [String]) async throws -> String {
        try await within(seconds: 10, adb, arguments).out
    }

    /// A phone that drops mid-command leaves adb waiting for good.
    private static func within(seconds: Int, _ adb: String, _ arguments: [String]) async throws -> Shell.Result {
        let asked = Task { try await Shell.run(adb, arguments) }
        let limit = Task {
            try await Task.sleep(for: .seconds(seconds))
            asked.cancel()
        }
        defer { limit.cancel() }
        return try await withTaskCancellationHandler { try await asked.value } onCancel: { asked.cancel() }
    }

    /// Drops adb's connection to a phone, which stays paired.
    public static func disconnect(_ phone: WirelessPhone, adb: String) async {
        // adb can hold one phone twice, by its name and by its address.
        var serial: String? = phone.serial
        for _ in 0..<3 {
            guard let next = serial else { break }
            _ = try? await ask(adb, ["disconnect", next])
            serial = (try? await phones(adb, known: [phone]))?.first { $0.id == phone.id }?.serial
        }
    }

    /// Where a phone says it is now, by its id: the port changes when Wireless debugging is switched.
    public static func address(of id: String, adb: String) async -> String? {
        guard let services = try? await ask(adb, ["mdns", "services"]) else { return nil }
        return PhonePairing.offers(in: services, type: "_adb-tls-connect._tcp").first { WirelessPhone.id(of: $0.name) == id }?.address
    }

    public static func connect(_ address: String, adb: String) async {
        _ = try? await ask(adb, ["connect", address])
    }

    /// Opens an installed app. False for a name that is not a package's: it ends up in the phone's shell.
    public static func open(_ appId: String, on phone: WirelessPhone, adb: String) async -> Bool {
        guard appId.wholeMatch(of: /[A-Za-z][A-Za-z0-9_]*(\.[A-Za-z][A-Za-z0-9_]*)+/) != nil else { return false }
        let line = "monkey -p \(appId) -c android.intent.category.LAUNCHER 1"
        return (try? await within(seconds: 20, adb, ["-s", phone.serial, "shell", line]).ok) == true
    }

    public static func setAppearance(isDark: Bool, on phone: WirelessPhone, adb: String) async -> Bool {
        (try? await within(seconds: 20, adb, ["-s", phone.serial, "shell", "cmd uimode night \(isDark ? "yes" : "no")"]).ok) == true
    }

    /// Installs an .apk. Why not is said by adb's code only: the rest of its words can name the phone.
    public static func install(_ apk: URL, on phone: WirelessPhone, adb: String) async throws -> (ok: Bool, text: String) {
        // Long enough for a large app over Wi-Fi.
        let result = try await within(seconds: 600, adb, ["-s", phone.serial, "install", "-r", "-t", apk.path])
        if result.ok, result.out.contains("Success") { return (true, "Installed \(apk.deletingPathExtension().lastPathComponent)") }
        let code = (result.out + result.err).firstMatch(of: /Failure \[([A-Z0-9_]+)/).map { String($0.1) }
        return (false, "Install failed\(code.map { ": \($0)" } ?? "")")
    }
}
