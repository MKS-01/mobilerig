import Foundation
import MobileRigShared
import MobileRigShell
import MobileRigStream

/// This Mac's own way into GitHub, which its builds on the rig may read through.
public enum GitHubAccess {
    /// Whether GitHub knows this Mac's SSH key. It ends such a visit with 1, having no shell to give.
    public static func works() async -> Bool {
        let ssh = RigGitReads.ssh + [RigGitReads.host]
        return (try? await Shell.run(ssh[0], Array(ssh.dropFirst())))?.err.contains("successfully authenticated") == true
    }
}

extension Project {
    /// The GitHub owners a build may read from: those its files give an SSH address of. An https address may be public and
    /// needs no key, so of those only the one this repo itself belongs to counts.
    public func gitHubOwners() async throws -> [String] {
        func owners(_ pattern: String, in text: String) throws -> [String] {
            try text.matches(of: Regex(pattern + "([A-Za-z0-9][A-Za-z0-9_-]*)/", as: (Substring, Substring).self)).map { String($0.1) }.filter(GitRepo.isOwner)
        }
        let secure = "(?i:git@github\\.com[:/]|ssh://git@github\\.com(?::22)?/)", web = "(?i:https://github\\.com/)"
        // Also files not added to git yet, as those are sent too.
        let found = try await Shell.run(
            "/usr/bin/git", ["grep", "-hoIiE", "--untracked", "(git@|https://)github\\.com(:22)?[:/][A-Za-z0-9_-]+/"], in: folder.path)
        let home = (try? await Shell.run("/usr/bin/git", ["remote", "get-url", "origin"], in: folder.path))?.out ?? ""
        let own = try owners("(?:\(secure)|\(web))", in: home).map { $0.lowercased() }
        let all = try owners(secure, in: found.out) + owners(web, in: found.out).filter { own.contains($0.lowercased()) }
        var seen: Set<String> = []
        return Array(all.filter { seen.insert($0.lowercased()).inserted }.sorted().prefix(GitRepo.mostOwners))
    }
}
