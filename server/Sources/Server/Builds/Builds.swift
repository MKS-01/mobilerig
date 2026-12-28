// The build queue: runs a project's recipe as the build user, one at a time, and keeps each build's
// record, log and app.
import Darwin
import Foundation

/// Finished builds kept, and builds that may wait. Together they fit the list.
private let keep = 20
private let maxWaiting = 10
private let maxLines = 50_000
private let page = 500
/// How long output may keep coming after a command exits: a daemon it left can hold the pipe.
private let drainSeconds = 1.0
/// How long the group gets to end by itself before it is killed.
private let graceSeconds = 3.0
/// What a project's folder is renamed to on its way out. No project's name starts with a dot.
private let removing = ".removing-"

/// Asked to stop: by a person, or by mobilerigd leaving, when there is no time for a polite stop.
public final class Cancel: @unchecked Sendable {
    public enum Reason: Sendable { case asked, shutdown, tooLong }
    private let lock = NSLock()
    private var why: Reason?
    public init() {}
    public var reason: Reason? { lock.withLock { why } }
    /// The first reason stands, except that leaving overrides it.
    public func cancel(_ reason: Reason) { lock.withLock { if why == nil || reason == .shutdown { why = reason } } }
}

/// One shell command of a recipe.
public struct Step: Sendable {
    public var command: String
    public var cwd: String
    public var env: [String: String]
    public var cancel: Cancel
    public var line: @Sendable (String) -> Void
    /// Called again and again while it runs.
    public var tick: @Sendable () -> Void
}

/// Returns the exit code.
public typealias RunStep = @Sendable (Step) -> Int32

/// Runs a step in its own process group, so it can be stopped whole.
public let runStep: RunStep = { step in
    if step.cancel.reason != nil { return 130 }
    guard
        let child = try? Child(
            ["/bin/sh", "-c", "exec 2>&1\n\(step.command)"], env: step.env, cwd: step.cwd, output: .pipe,
            errors: .toOutput)
    else {
        step.line("The command could not be started.")
        return 127
    }
    var lines = Lines(longest: 8 * 1024)
    var killAt: Date?
    var killed = false
    child.pump(linger: drainSeconds) { _, bytes in
        lines.push(bytes, line: step.line)
    } tick: {
        step.tick()
        guard let reason = step.cancel.reason, !killed else { return }
        if reason == .shutdown || killAt.map({ Date() > $0 }) == true {
            child.signalGroup(SIGKILL)
            killed = true
        } else if killAt == nil {
            child.signalGroup(SIGTERM)
            killAt = Date() + graceSeconds
        }
    }
    // Output can close well before the command ends.
    while child.wait(0.1) == nil {
        step.tick()
        if let reason = step.cancel.reason {
            if reason == .shutdown || killAt.map({ Date() > $0 }) == true {
                child.signalGroup(SIGKILL)
            } else if killAt == nil {
                child.signalGroup(SIGTERM)
                killAt = Date() + graceSeconds
            }
        }
    }
    lines.flush(line: step.line)
    // Whatever the command left running ends with it, also what ignores SIGTERM.
    if child.signalGroup(SIGTERM) {
        let limit = Date() + graceSeconds
        while Date() < limit, child.signalGroup(0) { Thread.sleep(forTimeInterval: 0.1) }
        child.signalGroup(SIGKILL)
    }
    return child.exitCode ?? 1
}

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

public struct BuildOptions: Sendable {
    /// Where the app puts each project's source.
    public var projects: String
    /// Where build records, logs and APKs are kept (0700).
    public var store: String
    /// The build user's home; it is cut from logs.
    public var home: String
    /// What a recipe's commands see. mobilerigd's own environment is never passed on.
    public var env: [String: String]
    /// The rig's callsign, written over its hostname in logs.
    public var rig: String
    public var audit: AuditLog?
    public var run: RunStep = runStep
    /// Reads an APK's application id, so an install can open the app.
    public var appId: @Sendable (String) -> String? = { _ in nil }
    /// Ends what a stopped build left outside its process group, such as Gradle's daemon.
    public var stopLeftovers: @Sendable () -> Void = {}
    /// Clears what a stopped build left half done, before the next one; returns what it cleared.
    public var tidy: @Sendable () -> [String] = { [] }
    /// How long a build may print nothing before the log says it is still running.
    public var quiet: TimeInterval = 60
    public var timeout: TimeInterval = 60 * 60

    public init(projects: String, store: String, home: String, env: [String: String], rig: String, audit: AuditLog? = nil) {
        (self.projects, self.store, self.home, self.env, self.rig, self.audit) = (projects, store, home, env, rig, audit)
    }
}

public final class BuildQueue: @unchecked Sendable {
    private let o: BuildOptions
    /// Guards everything below. Held only for bookkeeping, never while a command runs.
    private let lock = NSRecursiveLock()
    private var builds: [Int: Build] = [:]
    private var logs: [Int: [String]] = [:]
    private var running: (id: Int, cancel: Cancel)?
    private var closed = false
    private var last = 0

    public init(_ options: BuildOptions) {
        o = options
        try? FileManager.default.createDirectory(atPath: o.store, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        for name in (try? FileManager.default.contentsOfDirectory(atPath: o.store)) ?? [] {
            // A half-written record is not a build.
            guard let data = FileManager.default.contents(atPath: "\(o.store)/\(name)/build.json"),
                var b = try? JSONDecoder().decode(Build.self, from: data), b.id > 0, Name.isProject(b.project)
            else { continue }
            // Whatever was under way died with the last mobilerigd.
            if !b.isDone {
                (b.status, b.finishedAt, b.error) = (.failed, Self.now(), "mobilerigd restarted before it finished.")
                save(b)
                o.audit?.record("build.end", "\(b.project) #\(b.id) failed", ok: false, by: b.by)
            }
            builds[b.id] = b
        }
        // A removal that mobilerigd did not live to finish.
        for name in (try? FileManager.default.contentsOfDirectory(atPath: o.projects)) ?? [] where name.hasPrefix(removing) {
            _ = Self.delete("\(o.projects)/\(name)")
        }
        // A cleared build's number is not given out again: the audit log still names it.
        last = Int((try? String(contentsOfFile: "\(o.store)/last", encoding: .utf8)) ?? "") ?? 0
    }

    private static func now() -> Int { Int(Date().timeIntervalSince1970 * 1000) }
    private func folder(_ id: Int) -> String { "\(o.store)/\(id)" }
    /// Where a build's artifact is kept: an .app zipped, an .apk as it is.
    private func kept(_ id: Int, _ name: String, _ platform: Device.Platform?) -> String { "\(folder(id))/\(name)\(platform == .ios ? ".zip" : "")" }
    private var newest: [Build] { builds.values.sorted { $0.id > $1.id } }

    // A full disk must not leave the queue stuck: the build still ends in memory.
    private func save(_ b: Build) {
        do {
            try json(b).write(to: URL(filePath: "\(folder(b.id))/build.json"))
        } catch {
            FileHandle.standardError.write(Data("mobilerigd: could not save build #\(b.id)\n".utf8))
        }
    }

    private func remove(_ id: Int) {
        builds[id] = nil
        logs[id] = nil
        try? FileManager.default.removeItem(atPath: folder(id))
    }

    private func prune() {
        for b in newest.filter(\.isDone).dropFirst(keep) { remove(b.id) }
    }

    /// Only the running build and the one being read stay in memory.
    private func load(_ id: Int) {
        guard logs[id] == nil else { return }
        let text = (try? String(contentsOfFile: "\(folder(id))/log.txt", encoding: .utf8)) ?? ""
        for other in logs.keys where other != running?.id { logs[other] = nil }
        logs[id] = text.split(separator: "\n", omittingEmptySubsequences: false).dropLast().map(String.init)
    }

    private func write(_ id: Int, _ line: String) {
        lock.lock()
        defer { lock.unlock() }
        load(id)
        let count = logs[id]!.count
        guard count <= maxLines else { return }
        let text =
            count == maxLines
            ? "… log cut: too long to keep"
            : redact(line, home: o.home, rig: o.rig).replacingOccurrences(of: "\n", with: " ")
        logs[id]!.append(text)
        // Kept in memory while it is read, when the disk won't take it.
        let fd = open("\(folder(id))/log.txt", O_WRONLY | O_APPEND | O_CREAT, 0o600)
        guard fd >= 0 else { return }
        defer { close(fd) }
        _ = Data("\(text)\n".utf8).withUnsafeBytes { Darwin.write(fd, $0.baseAddress, $0.count) }
    }

    /// Runs one queued build to its end; returns the error, or nil when it passed.
    private func build(_ b: inout Build, _ cancel: Cancel) throws -> String? {
        let id = b.id
        let root = "\(o.projects)/\(b.project)"
        guard let source = try? String(contentsOfFile: "\(root)/\(recipeFile)", encoding: .utf8) else {
            return "\(recipeFile) can't be read."
        }
        let ios = b.platform == .ios
        let recipe = try parseRecipe(source, for: ios ? .ios : .android)
        let cwd = "\(root)/\(recipe.dir)"
        let limit = Date() + o.timeout

        func step(_ command: String, at: String) -> Int32 {
            write(id, "$ \(command)")
            let quiet = Quiet(every: o.quiet)
            return o.run(
                Step(
                    command: command, cwd: at, env: o.env, cancel: cancel,
                    line: { [self] line in
                        quiet.heard()
                        write(id, line)
                    },
                    // A big download prints nothing for minutes: say so, or it looks stuck.
                    tick: { [self] in
                        if Date() > limit { cancel.cancel(.tooLong) }
                        if let minutes = quiet.due() { write(id, "… no output for \(minutes) min, still running") }
                    }))
        }

        for package in o.tidy() { write(id, "Cleared \(package), which a stopped build left half installed.") }
        if let prepare = recipe.prepare {
            let code = step(prepare, at: root)
            if code != 0 { return "prepare exited with \(code)." }
        }
        let code = step(recipe.debug, at: cwd)
        if code != 0 { return "The build exited with \(code)." }

        func modified(_ path: String) -> Date {
            (try? FileManager.default.attributesOfItem(atPath: path))?[.modificationDate] as? Date ?? .distantPast
        }
        guard let found = glob(recipe.artifact, in: cwd, folders: ios).map({ ($0, modified($0)) }).max(by: { $0.1 < $1.1 })?.0 else {
            return "No file matches artifact \"\(recipe.artifact)\"."
        }
        // A link in the project must not hand out a file from elsewhere on the rig.
        let real = URL(filePath: found).resolvingSymlinksInPath().path
        guard real.hasPrefix(URL(filePath: root).resolvingSymlinksInPath().path + "/") else {
            return "The artifact is outside the project."
        }
        let name = (found as NSString).lastPathComponent
        guard name.hasSuffix(ios ? ".app" : ".apk") else { return "The artifact is not an \(ios ? ".app" : ".apk"): \(name)" }
        // An .app is a folder. It is kept as an uploaded one arrives, so an install checks it the same way.
        let kept = kept(id, name, b.platform)
        if ios {
            let zip = ["/usr/bin/ditto", "-c", "-k", "--keepParent", "--norsrc", "--noextattr", "--noacl", real, kept]
            guard Child.run(zip, timeout: 300).ok else { return "The .app could not be packed." }
        } else {
            try FileManager.default.copyItem(atPath: real, toPath: kept)
        }
        let bytes = (try FileManager.default.attributesOfItem(atPath: kept))[.size] as? Int ?? 0
        b.artifact = Build.Artifact(name: name.cut(to: 128), bytes: bytes, appId: ios ? bundleId(real) : o.appId(kept))
        write(id, "Built \(name)")
        return nil
    }

    /// One at a time: a Gradle build takes several GB. With the lock held.
    private func next() {
        guard running == nil, !closed, var b = newest.last(where: { $0.status == .queued }) else { return }
        let cancel = Cancel()
        running = (b.id, cancel)
        (b.status, b.startedAt) = (.running, Self.now())
        builds[b.id] = b
        save(b)
        Thread.detachNewThread { [self] in
            var error: String?
            do {
                error = try build(&b, cancel)
            } catch let e as RecipeError {
                error = e.why
            } catch let e {
                error = redact(e.localizedDescription, home: o.home, rig: o.rig)
            }
            finish(&b, error, cancel)
        }
    }

    private func finish(_ b: inout Build, _ error: String?, _ cancel: Cancel) {
        lock.lock()
        defer { lock.unlock() }
        if closed { return }
        let reason = cancel.reason
        let why = reason == .tooLong ? "Stopped: it ran for too long." : reason != nil ? "Canceled." : error
        b.status = reason == .asked ? .canceled : why != nil ? .failed : .passed
        b.finishedAt = Self.now()
        if let why {
            (b.error, b.artifact) = (why.cut(to: 200), nil)
            write(b.id, why)
        }
        builds[b.id] = b
        save(b)
        // Before the next build: a daemon stuck in a download would hold it up too.
        if reason != nil { o.stopLeftovers() }
        o.audit?.record("build.end", "\(b.project) #\(b.id) \(b.status.rawValue)", ok: b.status == .passed, by: b.by)
        running = nil
        prune()
        next()
    }

    private var projects: [String] {
        ((try? FileManager.default.contentsOfDirectory(atPath: o.projects)) ?? [])
            .filter { Name.isProject($0) && FileManager.default.fileExists(atPath: "\(o.projects)/\($0)/\(recipeFile)") }
            .sorted()
    }

    /// Nil when its recipe can't be read; the build then says why.
    private func platforms(of project: String) -> [Device.Platform]? {
        guard let source = try? String(contentsOfFile: "\(o.projects)/\(project)/\(recipeFile)", encoding: .utf8),
            let recipes = try? parseRecipes(source)
        else { return nil }
        return [.android, .ios].filter { recipes[$0] != nil }
    }

    /// Whether anything is waiting or running, and when the last build ended.
    public var activity: (building: Bool, lastFinished: Int) {
        lock.withLock {
            (builds.values.contains { !$0.isDone }, builds.values.compactMap(\.finishedAt).max() ?? 0)
        }
    }

    /// What is waiting or running is always listed: the app checks it before copying.
    public func list() -> BuildList {
        let found = projects
        var platforms: [String: [Device.Platform]] = [:]
        for project in found.prefix(32) { platforms[project] = self.platforms(of: project) }
        return lock.withLock {
            let all = newest
            let active = all.filter { !$0.isDone }
            let done = all.filter(\.isDone).prefix(max(0, keep + maxWaiting - active.count))
            return BuildList(projects: Array(found.prefix(32)), platforms: platforms, builds: (active + done).sorted { $0.id > $1.id })
        }
    }

    /// With no platform, Android when the project has it.
    public func start(_ project: String, for asked: Device.Platform? = nil, by: String? = nil) -> BuildReply {
        let platform = asked ?? platforms(of: project)?.first ?? .android
        return lock.withLock {
            guard projects.contains(project) else {
                return BuildReply(ok: false, text: "No project \(project) on this rig: add its folder in the app, then build again.")
            }
            let waiting = newest.filter { $0.status == .queued }
            if let same = waiting.first(where: { $0.project == project && ($0.platform ?? .android) == platform }) {
                return BuildReply(ok: true, text: "Already queued as #\(same.id).", id: same.id)
            }
            if waiting.count >= maxWaiting { return BuildReply(ok: false, text: "The build queue is full.") }
            let id = max(last, builds.keys.max() ?? 0) + 1
            last = id
            try? Data(String(id).utf8).write(to: URL(filePath: "\(o.store)/last"))
            let b = Build(id: id, project: project, platform: platform, status: .queued, queuedAt: Self.now(), by: by)
            try? FileManager.default.removeItem(atPath: folder(id))
            try? FileManager.default.createDirectory(atPath: folder(id), withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
            builds[id] = b
            save(b)
            o.audit?.record("build.start", "\(project) #\(id)", ok: true, by: by)
            next()
            return BuildReply(ok: true, text: "Build #\(id) of \(project).", id: id)
        }
    }

    public func cancel(_ id: Int, by: String? = nil) -> BuildReply {
        lock.withLock {
            guard var b = builds[id], !b.isDone else {
                return BuildReply(ok: false, text: "Build #\(id) is not waiting or running.", id: id)
            }
            let canceling = BuildReply(ok: true, text: "Canceling #\(id).", id: id)
            // A stopped build takes a moment to end: asking again is not a second cancel.
            if let running, running.id == id, running.cancel.reason != nil { return canceling }
            o.audit?.record("build.cancel", "\(b.project) #\(id)", ok: true, by: by)
            if let running, running.id == id {
                running.cancel.cancel(.asked)
            } else {
                (b.status, b.finishedAt, b.error) = (.canceled, Self.now(), "Canceled.")
                builds[id] = b
                save(b)
                prune()
            }
            return canceling
        }
    }

    /// Deletes a project's finished builds, with their output and apps.
    public func clear(_ project: String, by: String? = nil) -> (ok: Bool, text: String) {
        lock.withLock {
            let done = builds.values.filter { $0.project == project && $0.isDone }
            if done.isEmpty { return (false, "No finished builds of \(project).") }
            forget(done)
            let count = "\(done.count) build\(done.count == 1 ? "" : "s")"
            o.audit?.record("build.clear", "\(project) (\(count))", ok: true, by: by)
            return (true, "Cleared \(count) of \(project).")
        }
    }

    /// With the lock held.
    private func forget(_ done: [Build]) {
        // Written before the builds go, so that a number is never given twice.
        last = max(last, builds.keys.max() ?? 0)
        try? Data(String(last).utf8).write(to: URL(filePath: "\(o.store)/last"))
        for b in done { remove(b.id) }
    }

    /// Deletes a project from the rig: its source, what was installed beside it, and its builds.
    public func removeProject(_ project: String, by: String? = nil) -> (ok: Bool, text: String) {
        let folder = "\(o.projects)/\(project)", gone = "\(o.projects)/\(removing)\(UUID().uuidString)"
        let refused: String? = lock.withLock {
            // By its listed name: the disk takes "ALPHA" for "alpha", which the checks below would not.
            let listed = (try? FileManager.default.contentsOfDirectory(atPath: o.projects)) ?? []
            guard Name.isProject(project), listed.contains(project) else {
                return "No project \(project) on this rig."
            }
            guard !builds.values.contains(where: { $0.project == project && !$0.isDone }) else {
                return "\(project) is being built. Wait for it, or stop it."
            }
            // Renamed here and deleted below: a large project takes a while, and the lock is not held for that.
            guard rename(folder, gone) == 0 else { return "\(project) could not be removed." }
            // The list of what was sent goes with it.
            unlink("\(folder).files")
            forget(builds.values.filter { $0.project == project })
            // Said before the delete, which an update of the rig can cut short.
            o.audit?.record("project.remove", project, ok: true, by: by)
            return nil
        }
        if let refused { return (false, refused) }
        if Self.delete(gone) { return (true, "Removed \(project).") }
        o.audit?.record("project.remove", "\(project) (files left)", ok: false, by: by)
        return (false, "Not all of \(project)’s files could be deleted.")
    }

    /// A build may leave folders that nothing can be taken out of. A link goes, never what it points to.
    private static func delete(_ path: String) -> Bool {
        let files = FileManager.default
        if (try? files.removeItem(atPath: path)) != nil { return true }
        func unlock(_ folder: String) {
            guard (try? files.attributesOfItem(atPath: folder))?[.type] as? FileAttributeType == .typeDirectory else { return }
            chmod(folder, 0o700)
            for name in (try? files.contentsOfDirectory(atPath: folder)) ?? [] { unlock("\(folder)/\(name)") }
        }
        unlock(path)
        return (try? files.removeItem(atPath: path)) != nil
    }

    public func log(_ id: Int, from: Int) -> BuildLog? {
        lock.withLock {
            guard let b = builds[id] else { return nil }
            load(id)
            let all = logs[id]!
            let start = min(max(0, from), all.count)
            let lines = Array(all[start..<min(all.count, start + page)])
            return BuildLog(build: b, from: start, next: start + lines.count, lines: lines)
        }
    }

    /// The APK of a passed build, or its .app, zipped.
    public func artifact(_ id: Int) -> (path: String, build: Build)? {
        lock.withLock {
            guard let b = builds[id], b.status == .passed, let name = b.artifact?.name else { return nil }
            let path = kept(id, name, b.platform)
            return FileManager.default.fileExists(atPath: path) ? (path, b) : nil
        }
    }

    /// Stops the running build, for when mobilerigd exits.
    public func stop() {
        let cancel = lock.withLock {
            closed = true
            return running?.cancel
        }
        guard let cancel else { return }
        cancel.cancel(.shutdown)
        o.stopLeftovers()
        // Long enough for the step's next tick to take the build's processes with it.
        Thread.sleep(forTimeInterval: 0.3)
    }

    /// Ends what builds leave behind in memory, when none is running.
    public func rest() {
        if lock.withLock({ running == nil }) { o.stopLeftovers() }
    }
}

/// How long a command has printed nothing.
private final class Quiet: @unchecked Sendable {
    private let every: TimeInterval
    private let lock = NSLock()
    private var last = Date()
    private var said = Date()

    init(every: TimeInterval) { self.every = every }

    func heard() { lock.withLock { (last, said) = (Date(), Date()) } }

    /// The minutes of silence, once every `every` seconds of it.
    func due() -> Int? {
        lock.withLock {
            guard Date().timeIntervalSince(said) >= every else { return nil }
            said = Date()
            return max(1, Int((Date().timeIntervalSince(last) / 60).rounded()))
        }
    }
}

/// The .app's bundle id, so an install can open it.
private func bundleId(_ app: String) -> String? {
    guard let data = FileManager.default.contents(atPath: "\(app)/Info.plist"),
        let info = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any],
        let id = info["CFBundleIdentifier"] as? String
    else { return nil }
    return id.utf8.count <= 128 && matches(id, #/[A-Za-z0-9][A-Za-z0-9\-]*(\.[A-Za-z0-9\-]+)+/#) ? id : nil
}

/// aapt2 ships in every build-tools version, so a rig that has built an APK can read it.
public func aapt2AppId(sdk: String) -> @Sendable (String) -> String? {
    { apk in
        let root = "\(sdk)/build-tools"
        let versions = (try? FileManager.default.contentsOfDirectory(atPath: root)) ?? []
        guard let version = versions.max(by: { $0.localizedStandardCompare($1) == .orderedAscending }) else { return nil }
        // A hung tool must not hold the queue.
        let id = Child.run(["\(root)/\(version)/aapt2", "dump", "packagename", apk], timeout: 30).text
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return id.utf8.count <= 128 && matches(id, #/[A-Za-z0-9_]+(\.[A-Za-z0-9_]+)+/#) ? id : nil
    }
}
