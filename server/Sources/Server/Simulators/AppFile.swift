// An uploaded simulator app: unpacked and checked before simctl sees it.
import Darwin
import Foundation

/// Limits on what an uploaded archive may unpack to.
struct AppLimits {
    var bytes = 2 * 1024 * 1024 * 1024
    var entries = 50_000
}

enum Unpacked {
    /// The .app, and the folder to remove once it is installed.
    case app(String, folder: String)
    case refused(String)
}

private func realPath(_ path: String) -> String? {
    guard let resolved = realpath(path, nil) else { return nil }
    defer { free(resolved) }
    return String(cString: resolved)
}

/// The .app folders under `folder`, or nil if any link in it leads out (or nowhere).
private func findApps(_ folder: String) -> [String]? {
    guard let root = realPath(folder).map({ $0 + "/" }) else { return nil }
    var apps: [String] = []
    // Walked by hand: an enumerator that follows links would follow the very ones being checked.
    func walk(_ at: String, inApp: Bool) -> Bool {
        guard let names = try? FileManager.default.contentsOfDirectory(atPath: at) else { return false }
        return names.allSatisfy { name in
            let path = "\(at)/\(name)"
            var info = stat()
            guard lstat(path, &info) == 0 else { return false }
            if info.st_mode & S_IFMT == S_IFLNK {
                // The real path, not the text of the link: links can be chained to mislead.
                return realPath(path).map { ($0 + "/").hasPrefix(root) } ?? false
            }
            guard info.st_mode & S_IFMT == S_IFDIR else { return true }
            let isApp = !inApp && name.lowercased().hasSuffix(".app")
            if isApp { apps.append(path) }
            return walk(path, inApp: inApp || isApp)
        }
    }
    return walk(folder, inApp: false) ? apps : nil
}

/// Unpacks a zipped simulator .app beside the upload and checks it before simctl sees it: sizes
/// first, then no link that leaves the folder, then that it is built for a simulator.
func unpackApp(_ zip: String, limits: AppLimits = AppLimits()) -> Unpacked {
    let listed = Child.run(["/usr/bin/zipinfo", "-t", zip])
    guard let m = listed.text.firstMatch(of: #/(\d+) files?, (\d+) bytes uncompressed/#), let count = Int(m.1), let bytes = Int(m.2)
    else { return .refused("That zip could not be read.") }
    guard count <= limits.entries, bytes <= limits.bytes else { return .refused("That zip unpacks to more than the rig allows.") }

    var template = Array("\((zip as NSString).deletingLastPathComponent)/app-XXXXXX".utf8CString)
    guard let made = mkdtemp(&template) else { return .refused("That zip could not be read.") }
    let folder = String(cString: made)
    func no(_ text: String) -> Unpacked {
        try? FileManager.default.removeItem(atPath: folder)
        return .refused(text)
    }
    // bsdtar refuses "..", absolute paths and writing through links unless told otherwise. The headers
    // can lie about sizes, so a file past the limit also stops it (512-byte blocks).
    let unpacked = Child.run(
        [
            "/bin/sh", "-c", #"ulimit -f "$1"; exec /usr/bin/bsdtar -xf "$2" -C "$3""#, "sh",
            String((limits.bytes + 511) / 512), zip, folder,
        ], timeout: 120)
    guard unpacked.ok else { return no("That zip could not be unpacked.") }
    guard let apps = findApps(folder) else { return no("That app links to files outside itself.") }
    guard apps.count == 1, let app = apps.first else { return no("The zip must hold exactly one .app.") }
    let plist = "\(app)/Info.plist"
    var isFolder: ObjCBool = false
    guard FileManager.default.fileExists(atPath: plist, isDirectory: &isFolder), !isFolder.boolValue else {
        return no("That .app has no Info.plist.")
    }
    let platforms = Child.run(["/usr/bin/plutil", "-extract", "CFBundleSupportedPlatforms", "json", "-o", "-", plist])
    guard platforms.ok, platforms.text.contains("\"iPhoneSimulator\"") else {
        return no("That app is built for a real iPhone. Build it for a simulator (iphonesimulator).")
    }
    return .app(app, folder: folder)
}

/// Why simctl refused an install, without its paths.
func simulatorInstallError(_ text: String) -> String {
    let code = text.firstMatch(of: #/domain=([A-Za-z]+), code=(\d+)/#)
    return "Install failed\(code.map { ": \($0.1) \($0.2)" } ?? ""). Is it built for Apple silicon and this iOS version?"
}
