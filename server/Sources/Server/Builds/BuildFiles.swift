// What a build's log may say, finding the files it made, and clearing SDK packages left half installed.
import Darwin
import Foundation

private let thisHost: String = {
    var buffer = [CChar](repeating: 0, count: 256)
    return gethostname(&buffer, buffer.count) == 0 ? String(cString: buffer) : ""
}()

/// Whether the text holds these bytes: a quick no before a pattern, which takes some 50 µs to say the same.
/// Only for bytes that every match of that pattern has in it.
private func has(_ text: inout String, _ bytes: StaticString) -> Bool {
    text.withUTF8 { $0.count > 0 && memmem($0.baseAddress!, $0.count, bytes.utf8Start, bytes.utf8CodeUnitCount) != nil }
}

/// Logs name no user, host, home folder or network address.
func redact(_ line: String, home: String, rig: String, host: String = thisHost) -> String {
    var out = line
    if has(&out, "\u{1b}[") { out = out.replacing(#/\x{1b}\[[0-9;?]*[A-Za-z]/#, with: "") }  // terminal colour codes
    if !home.isEmpty {
        out = out.replacingOccurrences(of: "/private\(home)", with: "~").replacingOccurrences(of: home, with: "~")
    }
    if has(&out, "/Users/") { out = out.replacing(#/\/Users\/(?!Shared\b)[^\/\s:'"]+/#, with: "/Users/…") }
    // Private ranges only, so version numbers survive; the bridge's own 10.0.0.x may stay.
    if has(&out, "10.") || has(&out, "172.") || has(&out, "192.168.") || has(&out, "169.254.") {
        out = out.replacing(
            #/\b(?:(?:192\.168|169\.254|172\.(?:1[6-9]|2\d|3[01]))(?:\.\d{1,3}){2}|10(?!\.0\.0\.)(?:\.\d{1,3}){3})\b/#.wordBoundaryKind(.simple),
            with: "<address>")
    }
    let short = String(host.split(separator: ".").first ?? "")
    for name in [host, short] where name.count > 3 { out = out.replacingOccurrences(of: name, with: rig) }
    return out.cut(to: 1000)
}

/// Every file, or with `folders` every folder, under `root` matching `pattern`: `*`, `?`, `[…]`, `{a,b}` and `**`, as a shell has them.
func glob(_ pattern: String, in root: String, folders: Bool = false) -> [String] {
    if let m = pattern.firstMatch(of: #/\{([^{}]*)\}/#) {
        return m.1.split(separator: ",", omittingEmptySubsequences: false)
            .flatMap { glob(pattern.replacingCharacters(in: m.range, with: $0), in: root, folders: folders) }
    }
    let parts = pattern.split(separator: "/").map(String.init).filter { $0 != "." }
    var found: [String] = []
    var seen: Set<String> = []
    func walk(_ folder: String, _ at: Int) {
        guard at < parts.count else { return }
        let part = parts[at]
        let last = at == parts.count - 1
        func children() -> [String] { (try? FileManager.default.contentsOfDirectory(atPath: folder)) ?? [] }
        func isFolder(_ path: String) -> Bool {
            var info = stat()
            // Not through links: a `**` must not wander off or round in a circle.
            return lstat(path, &info) == 0 && info.st_mode & S_IFMT == S_IFDIR
        }
        func take(_ path: String) {
            var info = stat()
            if stat(path, &info) == 0, info.st_mode & S_IFMT == (folders ? S_IFDIR : S_IFREG), seen.insert(path).inserted { found.append(path) }
        }
        if part == "**" {
            walk(folder, at + 1)
            for name in children() where !name.hasPrefix(".") && isFolder("\(folder)/\(name)") {
                walk("\(folder)/\(name)", at)
            }
        } else if !part.contains(where: { "*?[".contains($0) }) {
            if last { take("\(folder)/\(part)") } else { walk("\(folder)/\(part)", at + 1) }
        } else {
            for name in children() where fnmatch(part, name, FNM_PERIOD) == 0 {
                if last { take("\(folder)/\(name)") } else { walk("\(folder)/\(name)", at + 1) }
            }
        }
    }
    walk(root, 0)
    return found
}

/// Removes Android SDK packages a stopped download left with only the installer's note:
/// Gradle takes such a folder for an installed package, and every later build fails.
@Sendable public func clearHalfInstalled(sdk: String) -> [String] {
    let files = FileManager.default
    func folders(in path: String) -> [String] {
        ((try? files.contentsOfDirectory(atPath: "\(sdk)/\(path)")) ?? []).filter { !$0.hasPrefix(".") }.map { path.isEmpty ? $0 : "\(path)/\($0)" }
            .filter { (try? files.attributesOfItem(atPath: "\(sdk)/\($0)"))?[.type] as? FileAttributeType == .typeDirectory }
    }
    let kinds = folders(in: "")
    let half = (kinds + kinds.flatMap { folders(in: $0) }).sorted().filter {
        (try? files.contentsOfDirectory(atPath: "\(sdk)/\($0)")) == [".installer"]
    }
    let cleared = half.filter { (try? files.removeItem(atPath: "\(sdk)/\($0)")) != nil }
    // The cut-off download, which only the note pointed to.
    if !cleared.isEmpty { try? files.removeItem(atPath: "\(sdk)/.temp") }
    return cleared
}
