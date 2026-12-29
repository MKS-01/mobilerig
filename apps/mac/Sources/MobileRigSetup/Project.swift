import Foundation
import MobileRigShell

/// A folder on this Mac that the rig builds. Sending it copies the source over pairing's SSH link.
public struct Project: Sendable {
    public let name: String
    public let folder: URL
    /// The tables its recipe has, of `android` and `ios`.
    public let platforms: [String]

    static let rigRoot = "/var/mobilerig/projects"
    /// Far past any real project's file list: a cut list would remove files on the rig.
    private static let listLimit = 32 * 1024 * 1024

    /// Only the name is read here: the rig checks the whole recipe before it runs anything.
    public init(folder: URL) throws {
        guard FileManager.default.fileExists(atPath: folder.path) else {
            throw Shell.Failure("\(folder.lastPathComponent) is no longer where it was. Choose the folder again.")
        }
        guard let recipe = try? String(contentsOf: folder.appending(path: "mobilerig.toml"), encoding: .utf8) else {
            throw Shell.Failure("No mobilerig.toml in \(folder.lastPathComponent). Add one to the project's root.")
        }
        guard let name = Self.name(inRecipe: recipe) else {
            throw Shell.Failure("mobilerig.toml needs a [project] name of letters, digits, - and _.")
        }
        (self.name, self.folder, self.platforms) = (name, folder, ["android", "ios"].filter(Self.scan(recipe).tables.contains))
    }

    /// The rig reads the file as TOML, so what is not really `[project] name` must not be taken for it.
    static func name(inRecipe toml: String) -> String? { scan(toml).name }

    static func scan(_ toml: String) -> (name: String?, tables: Set<String>) {
        var table = "", tables: Set<String> = []
        var name: String?
        var quote: String?
        for raw in toml.split(whereSeparator: \.isNewline) {
            let line = raw.trimmingCharacters(in: .whitespaces)
            // Inside a string over several lines, nothing is a header or a key.
            if let open = quote {
                if line.components(separatedBy: open).count % 2 == 0 { quote = nil }
                continue
            }
            if let header = line.wholeMatch(of: /\[\s*([^\]]*?)\s*\]\s*(#.*)?/) {
                table = String(header.1)
                tables.insert(table)
                continue
            }
            if let found = line.wholeMatch(of: /(project\s*\.\s*)?name\s*=\s*["']([A-Za-z0-9][A-Za-z0-9_\-]{0,47})["']\s*(#.*)?/),
                found.1 == nil ? table == "project" : table.isEmpty
            {
                name = name ?? String(found.2)
            }
            quote = ["\"\"\"", "'''"].first { line.components(separatedBy: $0).count % 2 == 0 }
        }
        return (name, tables)
    }

    private static func name(of path: String) -> String { String(path.split(separator: "/").last ?? Substring(path)) }

    /// Signing keys never leave this Mac, and neither do a release's settings. Android's debug keystore is not a secret,
    /// and local.properties names this Mac's SDK, which the rig does not have.
    static func staysHere(_ path: String) -> Bool {
        let name = name(of: path)
        if name == "debug.keystore" { return false }
        let secret = /.*\.(jks|keystore|bks|p12|pfx|p8|pk8|pem|key|mobileprovision)|(keystore|key|signing)\.properties|\.env\..*(prod|release|keys|vault).*/
        return name.wholeMatch(of: secret.ignoresCase().dotMatchesNewlines()) != nil || name == "local.properties"
    }

    /// An .env goes only once the person has said so, also one that git has. An example of one holds nothing.
    private static func isEnvironment(_ path: String) -> Bool {
        name(of: path).wholeMatch(of: /.*\.env(\..*)?/.ignoresCase().dotMatchesNewlines()) != nil
            && name(of: path).wholeMatch(of: /.*\.(example|sample|template)/.ignoresCase().dotMatchesNewlines()) == nil
    }

    static func mayLeaveThisMac(_ path: String) -> Bool { !staysHere(path) && !isEnvironment(path) }

    /// Named like settings, whatever tool reads them. A hidden folder is a tool's own.
    static func isConfig(_ path: String) -> Bool {
        guard !path.split(separator: "/").dropLast().contains(where: { $0.hasPrefix(".") }) else { return false }
        return isEnvironment(path)
            || name(of: path).wholeMatch(of: /\.[a-z]+rc(\.(json|ya?ml))?|.+\.(json|plist|properties|xcconfig|ya?ml|toml|ini|cfg|conf)/.ignoresCase()) != nil
    }

    /// Settings that are not simply sent: what git ignores, and every .env. `asked` may go with a build if the person says
    /// so, and `kept` never does.
    public func config() async throws -> (asked: [String], kept: [String]) {
        // Whole ignored folders, such as installed dependencies, are named and not looked into.
        let ignored = try await git(["--others", "--ignored", "--directory"]).filter { !$0.hasSuffix("/") }
        let known = try await git(["--cached", "--others"]).filter(Self.isEnvironment)
        var asked: [String] = [], kept: [String] = []
        for path in Set(ignored + known).sorted() where Self.isConfig(path) {
            guard let item = try? FileManager.default.attributesOfItem(atPath: folder.appending(path: path).path),
                let type = item[.type] as? FileAttributeType, [.typeRegular, .typeSymbolicLink].contains(type)
            else { continue }
            // The rig could not follow a link, and anything this long is no settings file.
            let fits = type == .typeRegular && (item[.size] as? Int ?? .max) <= 64 * 1024
            if fits, !Self.staysHere(path) { asked.append(path) } else { kept.append(path) }
        }
        return (Array(asked.prefix(Self.mostConfig)), kept)
    }

    /// The rig reads no more of the list.
    private static let mostConfig = 100

    /// Tracked and untracked files git does not ignore, minus what must not be copied.
    func files() async throws -> (sent: [String], submodules: [String]) {
        // Projects usually ignore debug.keystore, yet a debug build signs with it.
        let keys = try await git(["--others", "--ignored", "--", ":(glob)**/debug.keystore"])
            .filter { !$0.contains(/(^|\/)(node_modules|build)\//) }
        var seen: Set<String> = []
        var sent: [String] = [], submodules: [String] = []
        for path in try await git(["--cached", "--others"]) + keys where seen.insert(path).inserted {
            // A deleted but still tracked file has nothing to send; a submodule shows as a folder.
            let there = folder.appending(path: path).path
            guard let item = try? FileManager.default.attributesOfItem(atPath: there) else { continue }
            let type = item[.type] as? FileAttributeType
            if type == .typeDirectory {
                submodules.append(path.hasSuffix("/") ? String(path.dropLast()) : path)
            } else if type == .typeSymbolicLink, !FileManager.default.fileExists(atPath: there) {
                // openrsync gives up on a link to nothing, after the rig's old files are already gone.
                continue
            } else if Self.mayLeaveThisMac(path) {
                sent.append(path)
            }
        }
        return (sent, submodules)
    }

    private func git(_ arguments: [String]) async throws -> [String] {
        let all = ["ls-files", "-z", "--exclude-standard"] + arguments
        let result = try await Shell.run("/usr/bin/git", all, in: folder.path, keep: Self.listLimit)
        guard result.ok else {
            throw Shell.Failure("\(name) has to be a git repository: what is sent follows .gitignore. \(Shell.lastLine(result.err))")
        }
        guard result.out.utf8.count < Self.listLimit else { throw Shell.Failure("\(name) has too many files to send.") }
        return result.out.split(separator: "\0").map(String.init)
    }

    /// Removes what the last send put there and this one does not, then records this one. It runs
    /// before the copy: a file may have become a folder, or changed only the case of its name.
    /// Only files we sent are removed, so node_modules and build folders on the rig stay, and
    /// nothing is removed through a link. $1 is the project, $2 its list; the new list is stdin.
    static let prune = #"""
        cd "$1" && new=$(mktemp) && tr "\0" "\n" | LC_ALL=C sort > "$new" &&
        if [ -f "$2" ]; then LC_ALL=C comm -23 "$2" "$new" | while IFS= read -r f; do
          case "$f" in /*|..|../*|*/..|*/../*) continue;; esac
          d=$f; while case $d in */*) true;; *) false;; esac; do d=${d%/*}; [ -L "$d" ] && continue 2; done
          if [ -d "$f" ] && [ ! -L "$f" ]; then continue; fi
          rm -f -- "$f"
          d=$f; while case $d in */*) true;; *) false;; esac; do d=${d%/*}; rmdir -- "$d" 2>/dev/null || break; done
        done; fi && mv "$new" "$2"
        """#

    /// Sends the source to the rig, into the build user's folder.
    /// - Returns: the submodules, which are not sent.
    /// `config`: the settings files the person chose. The rig deletes those after the project's builds.
    @discardableResult
    public func send(to rig: String, config: [String] = []) async throws -> [String] {
        let found = try await files()
        let config = config.filter { Self.isConfig($0) && !Self.staysHere($0) }
        let list = (found.sent + config).map { "\($0)\0" }.joined()
        guard !list.isEmpty else { throw Shell.Failure("\(name) has no files to send.") }
        let there = "\(Self.rigRoot)/\(name)"
        // The build user can't read the owner's home, where an SSH command starts.
        let asMobileRig = "cd /tmp && \(RigTrust.asMobileRig)"
        let pruned = try await Shell.ssh(
            rig, "\(asMobileRig) mkdir -p \(Shell.quoted(there)) && \(RigTrust.asMobileRig) sh -c \(Shell.quoted(Self.prune)) sh \(Shell.quoted(there)) \(Shell.quoted("\(there).files")) && \(RigTrust.asMobileRig) rm -f \(Shell.quoted("\(there).config")) \(Shell.quoted("\(there).config.gone"))",
            input: list)
        guard pruned.ok else { throw Shell.Failure("\(rig) did not take \(name). \(Shell.lastLine(pruned.err))") }
        if !config.isEmpty {
            // Before the files themselves: the rig deletes what is listed, also when the copy is cut short.
            let listed = try await Shell.ssh(
                rig, "\(asMobileRig) sh -c \(Shell.quoted("umask 077; cat > \"$1\"")) sh \(Shell.quoted("\(there).config"))",
                input: config.map { "\($0)\0" }.joined())
            guard listed.ok else { throw Shell.Failure("\(rig) did not take \(name). \(Shell.lastLine(listed.err))") }
        }
        let copied = try await Shell.run("/usr/bin/rsync", [
            "-a",
            // A folder that became a file or a link is replaced, whatever the rig left in it.
            "--force", "--from0", "--files-from=-",
            "--rsh=/usr/bin/ssh -T -o BatchMode=yes -o ConnectTimeout=5 \((Shell.alive + Shell.way).joined(separator: " "))",
            "--rsync-path=\(asMobileRig) /opt/homebrew/bin/rsync",
            "./", "\(rig):\(there)/",
        ], input: list, in: folder.path)
        guard copied.ok else { throw Shell.Failure("\(name) was not copied to \(rig). \(Shell.lastLine(copied.err))") }
        return found.submodules
    }
}
