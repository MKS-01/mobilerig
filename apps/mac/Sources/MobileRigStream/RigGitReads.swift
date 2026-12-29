import Foundation
import MobileRigShared

/// Lets builds of one project that this Mac started read private GitHub repos (docs/PROTOCOL.md, `/v1/git`). This Mac reads
/// them with its own SSH key, which never leaves it, and passes the bytes on. It runs only `git-upload-pack`, git's word for
/// a read, and only for owners the project's files name: the rig checks both too, but here is where the key is.
public struct RigGitReads: Sendable {
    let link: RigLink
    let project: String
    let owners: [String]
    /// What reads a repo. Another one only in tests.
    let reader: @Sendable (GitRepo) -> [String]

    public init(over link: RigLink, project: String, owners: [String]) {
        self.init(over: link, project: project, owners: owners) {
            Self.ssh + ["-o", "SetEnv=GIT_PROTOCOL=version=2", Self.host, "git-upload-pack '\($0.words).git'"]
        }
    }
    init(over link: RigLink, project: String, owners: [String], reader: @escaping @Sendable (GitRepo) -> [String]) {
        (self.link, self.project, self.owners, self.reader) = (link, project, owners, reader)
    }

    public static let host = "git@github.com"
    /// The person's own ssh, with their config and keys. It asks nothing, and opens nothing but this one command.
    public static let ssh = [
        "/usr/bin/ssh", "-T", "-o", "BatchMode=yes", "-o", "ConnectTimeout=10", "-o", "ServerAliveInterval=15", "-o", "ForwardAgent=no",
        "-o", "ClearAllForwardings=yes", "-o", "ControlMaster=no", "-o", "ControlPath=none",
    ]

    /// Until the project's builds are done, the link goes or the task is canceled. `opened` is called when a build may start.
    @concurrent
    public func run(opened: @Sendable () async -> Void) async -> RigTunnel.Ending {
        let socket = link.tunnelSocket("/v1/git", query: "project=\(project)&owners=\(owners.joined(separator: ","))")
        return await RigTunnel.follow(socket, opened: opened) { message in
            guard message.type == "read", let id = message.connection, let repo = message.repo.flatMap(GitRepo.init) else { return }
            await carry(id, repo)
        }
    }

    private enum Failure: String { case repo, github }

    private func carry(_ id: String, _ repo: GitRepo) async {
        let socket = link.tunnelSocket("/v1/git/\(id)")
        socket.resume()
        defer { socket.cancel(with: .goingAway, reason: nil) }
        func fail(_ why: Failure) async {
            try? await socket.send(.string(#"{"type":"failed","why":"\#(why.rawValue)"}"#))
            // The rig closes it once git has heard.
            while (try? await socket.receive()) != nil {}
        }
        guard repo.isOwned(byOneOf: owners) else { return await fail(.repo) }
        let process = Process(), out = Pipe(), into = Pipe()
        let command = reader(repo)
        (process.executableURL, process.arguments) = (URL(filePath: command[0]), Array(command.dropFirst()))
        (process.standardInput, process.standardOutput, process.standardError) = (into, out, FileHandle.nullDevice)
        // It may stop listening before git has said all: that fails a write, and must not end the app.
        _ = fcntl(into.fileHandleForWriting.fileDescriptor, F_SETNOSIGPIPE, 1)
        let ended = AsyncStream<Int32> { ended in
            process.terminationHandler = {
                ended.yield($0.terminationStatus)
                ended.finish()
            }
        }
        guard (try? process.run()) != nil else { return await fail(.github) }
        await withTaskCancellationHandler {
            await withTaskGroup { group in
                group.addTask { await RigTunnel.ping(socket) }
                group.addTask { await Self.asks(from: socket, to: into.fileHandleForWriting) }
                var hasSaid = false
                let queue = DispatchQueue(label: "mobilerig.git")
                while let piece = await Self.read(out.fileHandleForReading, on: queue) {
                    hasSaid = true
                    guard (try? await socket.send(.data(piece))) != nil else { break }
                }
                // Nobody listens any more, or it is ending by itself.
                try? out.fileHandleForReading.close()
                var code: Int32 = -1
                for await status in ended { code = status }
                if code == 0 {
                    try? await socket.send(.data(Data()))
                    // What git still has to say, until the rig closes it.
                    _ = await group.next()
                } else if hasSaid {
                    socket.cancel(with: .internalServerError, reason: nil)
                } else {
                    // ssh keeps 255 for itself: it never got to ask for the repo.
                    try? await socket.send(.string(#"{"type":"failed","why":"\#((code == 255 ? Failure.github : .repo).rawValue)"}"#))
                    _ = await group.next()
                }
                group.cancelAll()
            }
        } onCancel: {
            socket.cancel(with: .goingAway, reason: nil)
            process.terminate()
        }
        if process.isRunning { process.terminate() }
    }

    /// Each piece waits for the one before, so git gets no further ahead than GitHub takes it.
    private static func asks(from socket: URLSessionWebSocketTask, to input: FileHandle) async {
        while case .data(let data)? = try? await socket.receive(), !data.isEmpty {
            guard (try? input.write(contentsOf: data)) != nil else { break }
        }
        try? input.close()
        // To its end, which is the rig's to say.
        while (try? await socket.receive()) != nil {}
    }

    private static func read(_ output: FileHandle, on queue: DispatchQueue) async -> Data? {
        await withCheckedContinuation { done in
            queue.async {
                var piece = Data(count: RigTunnel.pieceBytes)
                var got = 0
                repeat { got = piece.withUnsafeMutableBytes { Darwin.read(output.fileDescriptor, $0.baseAddress, $0.count) } } while got < 0 && errno == EINTR
                done.resume(returning: got > 0 ? piece.prefix(got) : nil)
            }
        }
    }
}
