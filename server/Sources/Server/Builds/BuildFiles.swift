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

/// Logs name no user, host, home folder or network address, and none of `secrets`.
func redact(_ line: String, home: String, rig: String, host: String = thisHost, secrets: [String] = []) -> String {
    var out = line
    for secret in secrets where out.contains(secret) { out = out.replacingOccurrences(of: secret, with: "<hidden>") }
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

/// The settings files a Mac sent with a project, which git ignores and which can hold passwords. They are there for its
/// builds and no longer. The app lists them beside the project, in `<project>.config`, before it sends them.
struct ConfigFiles {
    private static let most = 100
    private let root: String
    private let list: String
    /// The names stay when the files go, so that a later build can say what is missing.
    private let gone: String

    init(of project: String, in projects: String) {
        root = "\(projects)/\(project)"
        list = "\(root).config"
        gone = "\(root).config.gone"
    }

    private static func paths(in file: String) -> [String] {
        ((try? String(contentsOfFile: file, encoding: .utf8)) ?? "").split(separator: "\0").map(String.init)
            .filter { !$0.hasPrefix("/") && !$0.split(separator: "/").contains("..") }.prefix(most).map(\.self)
    }

    /// Those an earlier build had and this one does not.
    var missing: [String] { Self.paths(in: gone).filter { !FileManager.default.fileExists(atPath: "\(root)/\($0)") } }

    /// When the app listed them, or nil when there are none.
    var since: Date? { (try? FileManager.default.attributesOfItem(atPath: list))?[.modificationDate] as? Date }

    /// Their values, for the log to leave out.
    func secrets() -> [String] {
        let all = Self.paths(in: list).flatMap { path in
            (try? String(contentsOfFile: "\(root)/\(path)", encoding: .utf8)).map { Self.values(in: $0) } ?? []
        }
        // The longest first: one can hold another.
        return Array(Set(all)).sorted { ($0.count, $0) > ($1.count, $1) }
    }

    /// What follows `=` on a line, and long strings in quotes or tags with both letters and digits. Short ones are
    /// left: hiding every `true` would say more than it hides.
    static func values(in text: String) -> [String] {
        var found: [String] = []
        for line in text.split(whereSeparator: \.isNewline) {
            if let set = line.wholeMatch(of: #/\s*(?:export\s+)?[\w.:\/@\-]+\s*=\s*(.*?)\s*/#) {
                var value = String(set.1)
                if let quoted = value.wholeMatch(of: #/(["'])(.*?)\1\s*(?:\#.*)?/#) {
                    value = String(quoted.2)
                } else if let comment = value.firstRange(of: #/\s\#/#) {
                    value = String(value[..<comment.lowerBound])
                }
                if value.count >= 8 { found.append(value) }
            } else {
                for part in line.matches(of: #/[A-Za-z0-9_\-+\/=.:@]{16,}/#).map({ String($0.0) }) where part.contains(where: \.isNumber) && part.contains(where: \.isLetter) {
                    found.append(part)
                }
            }
        }
        return found
    }

    /// Never through a link: what is behind one was not sent.
    func remove() {
        for path in Self.paths(in: list) {
            var folder = root, isLinked = false
            for part in path.split(separator: "/").dropLast() {
                folder += "/\(part)"
                var info = stat()
                if lstat(folder, &info) != 0 || info.st_mode & S_IFMT != S_IFDIR { isLinked = true }
            }
            if !isLinked { unlink("\(root)/\(path)") }
        }
        rename(list, gone)
    }

    func forget() {
        unlink(list)
        unlink(gone)
    }

    /// The projects that have any.
    static func projects(in folder: String) -> [String] {
        ((try? FileManager.default.contentsOfDirectory(atPath: folder)) ?? []).filter { $0.hasSuffix(".config") }.map { String($0.dropLast(7)) }.filter(Name.isProject)
    }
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
