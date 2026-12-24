import Foundation

/// An app file a person picked for a device, checked here so that a wrong one is not sent first.
public enum AppFile {
    public enum Problem: LocalizedError, Equatable {
        case notAnApp(RigDevice.Platform)
        case realPhoneOnly
        case bundle
        case tooLarge
        case unreadable

        public var errorDescription: String? {
            switch self {
            case .notAnApp(.android): "This device takes an .apk."
            case .notAnApp(.ios): "This device takes a simulator .app, or a .zip holding one."
            case .realPhoneOnly: "That app is not built for a simulator. Build it for one (iphonesimulator)."
            case .bundle: "An .aab can't be installed directly. Build an .apk."
            case .tooLarge: "That app is over 512 MB."
            case .unreadable: "That file can't be read."
            }
        }
    }

    /// The rig's own limit (`installBytes`).
    static let maxBytes = 512 * 1024 * 1024

    /// The file to send: the one picked, or for a simulator's .app, which is a folder, a zip of it in `folder`.
    @concurrent
    public static func ready(_ file: URL, for platform: RigDevice.Platform, in folder: URL) async throws -> URL {
        var upload = file
        switch (platform, file.pathExtension.lowercased()) {
        case (.android, "apk"), (.ios, "zip"): break
        case (.android, "aab"): throw Problem.bundle
        case (.ios, "ipa"): throw Problem.realPhoneOnly
        case (.ios, "app"):
            guard isForSimulator(file) else { throw Problem.realPhoneOnly }
            upload = folder.appending(path: "app.zip")
            try zip(file, to: upload)
        default: throw Problem.notAnApp(platform)
        }
        guard let found = try? upload.resolvingSymlinksInPath().resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey]),
            found.isRegularFile == true, let bytes = found.fileSize, bytes > 0
        else { throw Problem.unreadable }
        guard bytes <= maxBytes else { throw Problem.tooLarge }
        return upload
    }

    /// A Mac app keeps its Info.plist in Contents, so it has none here.
    private static func isForSimulator(_ app: URL) -> Bool {
        guard let data = try? Data(contentsOf: app.appending(path: "Info.plist")),
            let info = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any]
        else { return false }
        return (info["CFBundleSupportedPlatforms"] as? [String])?.contains("iPhoneSimulator") == true
    }

    private static func zip(_ app: URL, to archive: URL) throws {
        let ditto = Process()
        ditto.executableURL = URL(filePath: "/usr/bin/ditto")
        // Without this Mac's extra attributes: they would arrive as stray files beside the app.
        ditto.arguments = ["-c", "-k", "--keepParent", "--norsrc", "--noextattr", "--noacl", app.path, archive.path]
        ditto.standardInput = FileHandle.nullDevice
        ditto.standardOutput = FileHandle.nullDevice
        ditto.standardError = FileHandle.nullDevice
        try ditto.run()
        ditto.waitUntilExit()
        guard ditto.terminationStatus == 0 else { throw Problem.unreadable }
    }
}
