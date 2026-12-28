import Foundation
import MobileRigShell

/// Files that builds make again by themselves, and what it costs when they are gone.
public struct Cache: Sendable, Identifiable, Equatable {
    public let id: String
    public let name: String
    /// What the next build has to do.
    public let cost: String
    public let folders: [URL]
    /// Tools that must not be running while it goes.
    let users: [Tool]
    /// The same for programs that hold no port, as a pattern for pgrep.
    var programs: String?
    /// Set for a project's own, which are checked against git.
    public var project: URL?
}

public enum Caches {
    public struct Problem: LocalizedError, Equatable {
        public let errorDescription: String?
        init(_ words: String) { errorDescription = words }
    }

    /// The ones every project shares. Only those that are there.
    @concurrent public static func shared(home: URL = .homeDirectory, temporary: URL = .temporaryDirectory) async -> [Cache] {
        // Left by a clear that was cut short.
        try? FileManager.default.removeItem(at: gone(home))
        let downloads = "The next build downloads what it needs again"
        func inside(_ folder: URL) -> [URL] { (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? [] }
        let metro = inside(temporary).filter { $0.lastPathComponent.hasPrefix("metro-") || $0.lastPathComponent.hasPrefix("haste-map-") }
        // Only the index: the folders beside it hold Local History, which nothing makes again.
        let studio = inside(home.appending(path: "Library/Caches/Google")).filter { $0.lastPathComponent.hasPrefix("AndroidStudio") }.map { $0.appending(path: "index") }
        func at(_ paths: String...) -> [URL] { paths.map { home.appending(path: $0) } }
        return [
            Cache(id: "gradle", name: "Gradle", cost: downloads, folders: at(".gradle/caches"), users: [.gradle, .kotlin]),
            Cache(id: "wrapper", name: "Gradle versions", cost: "Each project downloads its Gradle again", folders: at(".gradle/wrapper/dists"), users: [.gradle, .kotlin], programs: "GradleWrapperMain"),
            Cache(id: "studio", name: "Android Studio index", cost: "Android Studio reads each project again when it opens", folders: studio, users: [], programs: "/Android Studio[^/]*[.]app/Contents/MacOS/studio"),
            Cache(id: "konan", name: "Kotlin/Native", cost: "The next iOS build of a Kotlin app downloads its compiler again", folders: at(".konan"), users: [.gradle, .kotlin]),
            Cache(id: "xcode", name: "Xcode builds", cost: "Every Xcode project builds from the start once", folders: at("Library/Developer/Xcode/DerivedData"), users: [], programs: xcode),
            Cache(id: "support", name: "iPhone symbols", cost: "Xcode copies them from each iPhone again when it connects", folders: at("Library/Developer/Xcode/iOS DeviceSupport"), users: [], programs: xcode),
            Cache(id: "pods", name: "CocoaPods", cost: "The next pod install downloads again", folders: at("Library/Caches/CocoaPods"), users: [], programs: "/pod (install|update)"),
            Cache(id: "swiftpm", name: "Swift packages", cost: downloads, folders: at("Library/Caches/org.swift.swiftpm"), users: [], programs: "\(xcode)|/swift-(build|test|run|package)( |$)"),
            Cache(id: "pub", name: "Flutter packages", cost: "The next flutter pub get downloads again", folders: at(".pub-cache/hosted"), users: [.flutter]),
            Cache(id: "bun", name: "Bun packages", cost: "The next bun install downloads again", folders: at(".bun/install/cache"), users: [], programs: "(^|/)bunx?( .*)? (install|i|add|update|remove|x)( |$)|(^|/)bunx "),
            Cache(id: "npm", name: "npm packages", cost: "The next npm install downloads again", folders: at(".npm/_cacache"), users: [], programs: "(^|/)(npm|npx|npm-cli[.]js)( |$)"),
            Cache(id: "metro", name: "Metro", cost: "The next bundle is made from the start", folders: metro, users: [.metro, .expo]),
        ].compactMap { cache in
            let there = cache.folders.filter(isFolder)
            return there.isEmpty ? nil : Cache(id: cache.id, name: cache.name, cost: cache.cost, folders: there, users: cache.users, programs: cache.programs)
        }
    }

    /// What each mobile project under `root` has built, with Xcode's folder for it.
    @concurrent public static func projects(under root: URL, home: URL = .homeDirectory) async -> [Cache] {
        let derived = derivedData(home: home)
        return find(in: root.standardizedFileURL, depth: 3).compactMap { project in
            let inside = project.path + "/"
            let ofXcode = derived.filter { $0.workspace.hasPrefix(inside) }.map(\.folder), folders = built(in: project, depth: 4) + ofXcode
            guard !folders.isEmpty else { return nil }
            return Cache(
                id: project.path, name: project.lastPathComponent, cost: "Built apps in its build folders go too. The next build starts from nothing",
                folders: folders, users: [.gradle, .flutter], programs: ofXcode.isEmpty ? nil : xcode, project: project)
        }
    }

    /// In bytes on disk; nil when it can't be read. `quietly` gives way to everything else the Mac does.
    public static func size(of cache: Cache, quietly: Bool = false) async -> Int? {
        // du says what it could read also when it fails on some of it.
        guard let result = try? await Shell.run("/usr/sbin/taskpolicy", (quietly ? ["-b"] : []) + ["/usr/bin/du", "-skc"] + cache.folders.map(\.path)),
            let total = result.out.split(whereSeparator: \.isNewline).last?.split(whereSeparator: \.isWhitespace).first
        else { return nil }
        return Int(total).map { $0 * 1024 }
    }

    private static let xcode = "/Contents/MacOS/Xcode( |$)|/xcodebuild( |$)"
    /// Outside every project, so a clear that is cut short leaves nothing for git to pick up.
    private static func gone(_ home: URL) -> URL { home.appending(path: ".mobilerig/cleared") }

    /// Deletes it. Nothing goes while a tool uses it, through a link, or when git does not ignore all of it.
    public static func clear(_ cache: Cache, running: [Listener], home: URL = .homeDirectory) async throws {
        if let user = running.first(where: { cache.users.contains($0.tool) && isNear($0.project, cache.project) }) {
            throw Problem("\(user.tool.name) is running and uses these files. Stop it in Ports first.")
        }
        if let programs = cache.programs {
            let found = try await Shell.run("/usr/bin/pgrep", ["-f", programs])
            // 1 is none found; anything else but 0 is no answer.
            guard found.code == 1 else { throw Problem("A program that uses \(cache.name) is running. Quit it first.") }
        }
        for folder in cache.folders where !isFolder(folder) { throw Problem("\(cache.name) has changed. Look again before you clear it.") }
        if let project = cache.project {
            for folder in cache.folders where folder.path.hasPrefix(project.path + "/") {
                guard try await isOnlyBuilt(folder) else { throw Problem("\(folder.lastPathComponent) in \(cache.name) has files that git does not ignore, so nothing was cleared.") }
            }
        }
        for folder in cache.folders {
            // Moved aside first, so a build never sees half of it.
            let gone = gone(home).appending(path: UUID().uuidString)
            do {
                try FileManager.default.createDirectory(at: gone.deletingLastPathComponent(), withIntermediateDirectories: true)
                // On another disk it can't be moved aside, only deleted where it is.
                try await remove(rename(folder.path, gone.path) == 0 ? gone : folder)
            } catch { throw Problem("Not all of \(cache.name) could be cleared.") }
        }
    }

    @concurrent private static func remove(_ folder: URL) async throws { try FileManager.default.removeItem(at: folder) }

    // MARK: Finding

    /// A real folder, not a link to one.
    private static func isFolder(_ url: URL) -> Bool {
        (try? FileManager.default.attributesOfItem(atPath: url.path))?[.type] as? FileAttributeType == .typeDirectory
    }

    /// Whether a tool's project is this one, or one is inside the other. Unknown counts as yes.
    static func isNear(_ one: URL?, _ other: URL?) -> Bool {
        guard let one = one?.standardizedFileURL.path, let other = other?.standardizedFileURL.path else { return true }
        return one == other || one.hasPrefix(other + "/") || other.hasPrefix(one + "/")
    }

    /// Nothing in it is in git, or new there: a file that git does not ignore may be a person's.
    private static func isOnlyBuilt(_ folder: URL) async throws -> Bool {
        // A repository of its own inside may hold work that this one's git knows nothing of.
        let inner = try await Shell.run("/usr/bin/find", [folder.path, "-name", ".git", "-print", "-quit"], keep: 1024)
        guard inner.ok, inner.out.isEmpty else { return false }
        let known = try await Shell.run(
            "/usr/bin/git",
            ["-C", folder.deletingLastPathComponent().path, "ls-files", "--cached", "--others", "--exclude-standard", "--", folder.lastPathComponent], keep: 1024)
        // Any other failure says nothing about the folder, so it stays.
        return known.ok ? known.out.isEmpty : known.err.contains("not a git repository")
    }

    private static func names(in folder: URL) -> Set<String> { Set((try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []) }

    /// Folders worth looking into: no hidden ones, no packages, nothing built, no links.
    private static func below(_ folder: URL, _ names: Set<String>) -> [URL] {
        names.sorted().filter { !$0.hasPrefix(".") && !["node_modules", "Pods", "build", "DerivedData"].contains($0) && !$0.contains(".xc") && !$0.hasSuffix(".app") }
            .map { folder.appending(path: $0) }.filter(isFolder)
    }

    private static func isGradle(_ names: Set<String>) -> Bool { !names.isDisjoint(with: ["build.gradle.kts", "build.gradle", "settings.gradle.kts", "settings.gradle"]) }
    private static func isXcode(_ names: Set<String>) -> Bool { names.contains { $0.hasSuffix(".xcodeproj") || $0.hasSuffix(".xcworkspace") } }

    private static func find(in folder: URL, depth: Int) -> [URL] {
        let names = names(in: folder)
        let isMobile = names.contains("settings.gradle.kts") || names.contains("settings.gradle") || names.contains("pubspec.yaml") || isXcode(names)
            || (names.contains("package.json") && (names.contains("android") || names.contains("ios")))
        if isMobile { return [folder] }
        return depth == 0 ? [] : below(folder, names).flatMap { find(in: $0, depth: depth - 1) }
    }

    private static func built(in folder: URL, depth: Int) -> [URL] {
        let names = names(in: folder)
        var made: [String] = []
        // Not beside an Xcode project: Xcode builds elsewhere, so a `build` there may be a person's.
        if isGradle(names) || names.contains("pubspec.yaml") { made.append("build") }
        if isGradle(names) { made += [".gradle", ".cxx", ".kotlin"] }
        if names.contains("pubspec.yaml") { made.append(".dart_tool") }
        let here = made.filter(names.contains).map { folder.appending(path: $0) }.filter(isFolder)
        return here + (depth == 0 ? [] : below(folder, names).flatMap { built(in: $0, depth: depth - 1) })
    }

    private static func derivedData(home: URL) -> [(folder: URL, workspace: String)] {
        let all = home.appending(path: "Library/Developer/Xcode/DerivedData")
        return names(in: all).sorted().compactMap { name in
            let folder = all.appending(path: name)
            guard isFolder(folder), let info = NSDictionary(contentsOf: folder.appending(path: "info.plist")), let path = info["WorkspacePath"] as? String
            else { return nil }
            return (folder, path)
        }
    }
}
