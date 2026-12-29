// Private GitHub repos for a build. The Mac that started it reads them with its own SSH key and passes the bytes on: no key
// comes to the rig, and nothing here can ask for a push. git runs `mobilerigd git-read` in place of ssh, which asks at a
// Unix socket that is there only while a build runs.
import Darwin
import Foundation
import MobileRigShared

public final class GitReads: @unchecked Sendable {
    /// Tells `mobilerigd git-read` where to ask.
    static let socketKey = "MOBILERIG_GIT"
    /// A request is `owner/name` and a line break.
    private static let longestRequest = 160

    /// One Mac's word that builds of a project it started may read these owners' repos through it.
    final class Offer: @unchecked Sendable {
        let project: String
        let by: String
        let owners: [String]
        /// Asks the Mac to read one, under the id it picks the connection up by.
        let read: @Sendable (_ id: String, _ repo: GitRepo) -> Void
        let ended: @Sendable (_ code: Int, _ why: String) -> Void

        init(
            project: String, by: String, owners: [String], read: @escaping @Sendable (String, GitRepo) -> Void,
            ended: @escaping @Sendable (Int, String) -> Void
        ) { (self.project, self.by, self.owners, self.read, self.ended) = (project, by, owners, read, ended) }
    }

    /// Reads under way. Of its own, so they never take the place of a device's dev server.
    let links = Tunnels()
    private let path: String
    private let helper: String
    private let audit: AuditLog?
    private let lock = NSLock()
    private var offers: [Offer] = []
    private var build: (project: String, by: String?)?
    private var problem: String?
    private var source: DispatchSourceRead?

    /// `helper` is the shell command git runs in place of ssh.
    public init(path: String, helper: String, audit: AuditLog? = nil) {
        (self.path, self.helper, self.audit) = (path, helper, audit)
        unlink(path)
    }

    // MARK: The Mac's side

    /// A Mac offering again takes the place of its older offer, whose link may be a cable that was pulled.
    func add(_ offer: Offer) {
        let old = lock.withLock {
            let old = offers.filter { $0.project == offer.project && $0.by == offer.by }
            offers.removeAll { one in old.contains { $0 === one } }
            offers.append(offer)
            return old
        }
        for one in old { one.ended(1001, "offered again") }
    }

    func remove(_ offer: Offer) { lock.withLock { offers.removeAll { $0 === offer } } }

    /// The last build that this Mac started of the project has ended.
    func finished(_ project: String, by: String?) {
        for offer in lock.withLock({ offers.filter { $0.project == project && $0.by == by } }) { offer.ended(1000, "") }
    }

    func closeAll(_ why: String) { for offer in lock.withLock({ offers }) { offer.ended(1001, why) } }

    // MARK: The build's side

    /// Opens the socket, and says what the build's commands need to use it.
    func begin(_ project: String, by: String?) -> [String: String] {
        let offer = lock.withLock {
            (build, problem) = ((project, by), nil)
            return offers.first { $0.project == project && $0.by == by }
        }
        guard let fd = LocalSocket.listen(at: path) else { return [:] }
        let source = DispatchSource.makeReadSource(fileDescriptor: fd, queue: DispatchQueue(label: "mobilerig.git"))
        source.setEventHandler { [weak self] in
            while let self, let one = LocalSocket.accept(fd) { Thread.detachNewThread { self.serve(one) } }
        }
        source.setCancelHandler { close(fd) }
        source.activate()
        lock.withLock { self.source = source }
        var env = ["GIT_SSH_COMMAND": helper, "GIT_SSH_VARIANT": "ssh", Self.socketKey: path]
        // An address with https has no key to show: for these owners it is read the same way.
        for (i, owner) in (offer?.owners ?? []).enumerated() {
            env["GIT_CONFIG_KEY_\(i)"] = "url.ssh://git@github.com/\(owner)/.insteadOf"
            env["GIT_CONFIG_VALUE_\(i)"] = "https://github.com/\(owner)/"
            env["GIT_CONFIG_COUNT"] = "\(i + 1)"
        }
        return env
    }

    /// Why the last repo that could not be read was not, for a step that failed.
    var why: String? { lock.withLock { problem } }
    /// Before each step: one that passed did without that repo.
    func forgetWhy() { lock.withLock { problem = nil } }

    func end() {
        let source = lock.withLock {
            defer { (build, self.source) = (nil, nil) }
            return self.source
        }
        source?.cancel()
        unlink(path)
    }

    private func serve(_ fd: Int32) {
        guard LocalSocket.isOurs(fd), let line = LocalSocket.readLine(from: fd, limit: Self.longestRequest) else { return shut(fd) }
        guard let repo = GitRepo(line) else { return refuse(fd, "MobileRig reads only repos on GitHub.") }
        let (build, offer) = lock.withLock { (build, offers.first { $0.project == build?.project && $0.by == build?.by }) }
        guard let build else { return shut(fd) }
        guard let offer else {
            return refuse(fd, "\(repo.words) can't be read: the Mac that started this build does not offer its GitHub access. Build from the project's folder there, and keep it connected.")
        }
        // Never the owner: it can be a person's account name.
        guard repo.isOwned(byOneOf: offer.owners) else {
            audit?.record("git.read", "\(build.project): \(repo.name)", ok: false, by: build.by)
            return refuse(fd, "\(repo.words) can't be read: the project's files name no repo of \(repo.owner).")
        }
        let link = Link(fd) { [weak self] message in
            guard let words = Self.words(for: message, repo) else { return nil }
            self?.note(words)
            self?.audit?.record("git.read", "\(build.project): \(repo.name)", ok: false, by: build.by)
            return Self.refusal(words)
        }
        links.admit(link) { id in
            audit?.record("git.read", "\(build.project): \(repo.name)", ok: true, by: build.by)
            offer.read(id, repo)
        }
    }

    /// A Mac's `failed`, in words of ours. Nil for any other message.
    static func words(for message: Data, _ repo: GitRepo) -> String? {
        guard let said = fields(message, ["type", "why"]), said["type"] as? String == "failed" else { return nil }
        return switch said["why"] as? String {
        case "repo": "\(repo.words) can't be read by the GitHub account of the Mac that started this build, or there is no such repo."
        case "github": "\(repo.words) can't be read: the Mac that started this build could not sign in to GitHub with its SSH key."
        default: nil
        }
    }

    private func note(_ words: String) { lock.withLock { problem = words } }

    private func refuse(_ fd: Int32, _ words: String) {
        note(words)
        _ = LocalSocket.write(Self.refusal(words), to: fd)
        shut(fd)
    }

    private func shut(_ fd: Int32) { close(fd) }

    /// git's own way of saying no, which it prints as `remote error`: a packet, its length first.
    static func refusal(_ words: String) -> Data {
        let packet = "ERR \(words)\n"
        return Data((String(format: "%04x", packet.utf8.count + 4) + packet).utf8)
    }
}

// MARK: In place of ssh

struct GitRefusal: Error, Equatable { let text: String }

/// What git asked ssh for, when it is a read of a GitHub repo.
func gitRequest(_ arguments: [String]) throws(GitRefusal) -> GitRepo {
    var rest = arguments[...]
    while let option = rest.first, option.hasPrefix("-") {
        rest.removeFirst()
        if ["-o", "-p", "-i", "-l", "-F"].contains(option) { rest = rest.dropFirst() }
    }
    let host = rest.popFirst() ?? "", command = rest.joined(separator: " ")
    guard ["git@github.com", "github.com"].contains(host.lowercased()) else {
        throw GitRefusal(text: "Only repos on GitHub can be read through your Mac. For another host, set GIT_SSH_COMMAND in the recipe.")
    }
    guard let asked = command.wholeMatch(of: #/git[\- ]upload-pack '([^']*)'/#) else {
        throw GitRefusal(text: "A build can read from GitHub through your Mac, never push or do anything else there.")
    }
    guard let repo = GitRepo(String(asked.1)) else { throw GitRefusal(text: "That is not the address of a GitHub repo.") }
    return repo
}

/// `mobilerigd git-read …`, which git runs in place of ssh.
public func readThroughMac(_ arguments: [String]) -> Never {
    func fail(_ words: String) -> Never {
        FileHandle.standardError.write(Data("MobileRig: \(words)\n".utf8))
        exit(128)
    }
    let repo: GitRepo
    do { repo = try gitRequest(arguments) } catch { fail(error.text) }
    guard let path = ProcessInfo.processInfo.environment[GitReads.socketKey], let fd = LocalSocket.connect(to: path) else {
        fail("a repo can be read only while a build runs.")
    }
    guard LocalSocket.write(Data("\(repo.words)\n".utf8), to: fd) else { fail("mobilerigd did not answer.") }
    Thread.detachNewThread {
        LocalSocket.copy(from: 0, to: fd)
        shutdown(fd, SHUT_WR)
    }
    LocalSocket.copy(from: fd, to: 1)
    exit(0)
}

// MARK: The Mac's connection

extension Daemon {
    /// `/v1/git?project=&owners=`: open for as long as this Mac lets its builds of the project read those owners' repos.
    func offerGit(_ request: Request, by: String?, on connection: Connection) {
        guard let git = o.builds?.git else {
            _ = noBuilds.send(on: connection, keep: false)
            return
        }
        guard let socket = WebSocket.accept(request, on: connection) else { return expectSocket(connection) }
        let owners = (request.query["owners"] ?? "").split(separator: ",", omittingEmptySubsequences: false).map(String.init)
        guard let by, let project = request.query["project"], Name.isProject(project), owners.count <= GitRepo.mostOwners, owners.allSatisfy(GitRepo.isOwner)
        else {
            // Without what was asked for: it can be any text.
            o.audit?.record("git.offer", "a request that is not allowed", ok: false, by: by)
            return socket.close(code: 1008, reason: "That can't be offered.")
        }
        if o.paused() {
            _ = refusePaused(by, "git.offer", project)
            return socket.close(code: 1008, reason: pausedText)
        }
        let offer = GitReads.Offer(
            project: project, by: by, owners: owners, read: { socket.send(text: Outgoing.read($0, $1.words)) },
            ended: { socket.close(code: $0, reason: $1) })
        git.add(offer)
        o.audit?.record("git.offer", project, ok: true, by: by)
        socket.send(text: Outgoing.ready)
        socket.read(limit: Limits.controlMessageBytes) { _, _ in socket.close(code: 1008, reason: "nothing is sent here") }
        git.remove(offer)
        o.audit?.record("git.close", project, ok: true, by: by)
    }
}
