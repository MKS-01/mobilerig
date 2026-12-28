import Foundation
import MobileRigShell

/// What this Mac still needs for devices of its own.
public struct MacTools: Equatable, Sendable {
    public enum Android: Sendable {
        case missing, unopened
        /// The emulator is there, and not what `mobilerigd` makes one with. Android Studio itself can.
        case onlyInStudio
        case ready
    }

    public let hasXcode: Bool
    public let android: Android

    public static func look() async -> MacTools {
        let app = FileManager.default.fileExists(atPath: "/Applications/Xcode.app/Contents/Developer")
        return MacTools(hasXcode: await xcode() != nil || app, android: android())
    }

    /// The Xcode in use. The command line tools alone have no simulators.
    static func xcode() async -> String? {
        guard let said = try? await Shell.run("/usr/bin/xcode-select", ["-p"]), said.ok else { return nil }
        let folder = said.out.trimmingCharacters(in: .whitespacesAndNewlines)
        return folder.hasSuffix("/Contents/Developer") ? folder : nil
    }

    /// Android Studio brings the emulator on its first run, but not always the command-line tools or a system image
    /// with Google Play, and `mobilerigd` needs both to make a device.
    public static func android(sdk: String = AndroidTools.sdk(), studio: String = AndroidTools.studio) -> Android {
        let files = FileManager.default
        guard files.fileExists(atPath: "\(sdk)/emulator/emulator") else { return files.fileExists(atPath: studio) ? .unopened : .missing }
        let images = "\(sdk)/system-images"
        let hasImage = ((try? files.contentsOfDirectory(atPath: images)) ?? [])
            .contains { files.fileExists(atPath: "\(images)/\($0)/google_apis_playstore/arm64-v8a/system.img") }
        return hasImage && files.fileExists(atPath: "\(sdk)/cmdline-tools/latest/bin/avdmanager") ? .ready : .onlyInStudio
    }
}
