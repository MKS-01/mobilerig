import Foundation
import Synchronization

/// Runs the system's own tools. Every argument is handed over as it is; only `script` goes through a shell.
public enum Shell {
    public struct Result: Sendable {
        public let code: Int32
        public let out: String
        public let err: String
        public var ok: Bool { code == 0 }
    }

    public struct Failure: LocalizedError {
        let what: String
        public var errorDescription: String? { what }
        public init(_ what: String) { self.what = what }
    }

    /// The most that is kept of what a tool prints.
    public static let maxBytes = 1024 * 1024

    /// `heard` gets each piece of output as it comes. Cancelling the task ends the tool.
    @concurrent
    public static func run(
        _ tool: String, _ arguments: [String], input: String? = nil, in folder: String = "/tmp",
        keep: Int = maxBytes, heard: (@Sendable (String) -> Void)? = nil
    ) async throws -> Result {
        let process = Process()
        process.executableURL = URL(filePath: tool)
        process.arguments = arguments
        // Not the owner's home: _mobilerig can't enter it, and a command run as _mobilerig starts here.
        process.currentDirectoryURL = URL(filePath: folder)
        let (out, err, stdin) = (Pipe(), Pipe(), Pipe())
        (process.standardOutput, process.standardError) = (out, err)
        process.standardInput = input == nil ? FileHandle.nullDevice : stdin
        let ended = AsyncStream<Int32> { ended in
            process.terminationHandler = {
                ended.yield($0.terminationStatus)
                ended.finish()
            }
        }
        try process.run()
        if let input {
            let pipe = stdin.fileHandleForWriting
            // A tool that stops early must fail this write, not end the app.
            _ = fcntl(pipe.fileDescriptor, F_SETNOSIGPIPE, 1)
            // Off this task: a long input would block here while the tool's own output fills up.
            DispatchQueue.global().async {
                try? pipe.write(contentsOf: Data(input.utf8))
                try? pipe.close()
            }
        }
        return await withTaskCancellationHandler {
            async let printed = collect(out.fileHandleForReading, keep, heard)
            async let complained = collect(err.fileHandleForReading, keep, heard)
            let (o, e) = await (printed, complained)
            var code: Int32 = -1
            for await status in ended { code = status }
            return Result(code: code, out: o, err: e)
        } onCancel: {
            process.terminate()
        }
    }

    private static func collect(_ pipe: FileHandle, _ keep: Int, _ heard: (@Sendable (String) -> Void)?) async -> String {
        let pieces = AsyncStream<Data> { pieces in
            pipe.readabilityHandler = { pipe in
                let data = pipe.availableData
                if data.isEmpty {
                    pipe.readabilityHandler = nil
                    pieces.finish()
                } else {
                    pieces.yield(data)
                }
            }
        }
        var all = Data()
        for await piece in pieces {
            heard?(String(decoding: piece, as: UTF8.self))
            if all.count < keep { all.append(piece) }
        }
        return String(decoding: all, as: UTF8.self)
    }

    /// A line of shell on this Mac, with Homebrew's tools in reach.
    public static func script(_ line: String, input: String? = nil, heard: (@Sendable (String) -> Void)? = nil) async throws -> Result {
        try await run("/bin/bash", ["-c", "\(path) \(line)"], input: input, heard: heard)
    }

    /// A line of shell on the rig, over the SSH link that pairing set up. Never asks for anything.
    public static func ssh(_ rig: String, _ line: String, input: String? = nil) async throws -> Result {
        try await run("/usr/bin/ssh", ["-T", "-o", "BatchMode=yes", "-o", "ConnectTimeout=5"] + alive + way + [rig, "\(path) \(line)"], input: input)
    }

    /// Gives up 15 seconds after the cable is pulled; ssh itself would wait for minutes.
    static let alive = ["-o", "ServerAliveInterval=5", "-o", "ServerAliveCountMax=3"]

    private static let wireless = Mutex<String?>(nil)

    /// The rig's name on Wi-Fi while the cable is out, or nil. ssh checks the same host key either way.
    public static func reachRig(at host: String?) { wireless.withLock { $0 = host } }

    static var way: [String] { wireless.withLock { $0 }.map { ["-o", "HostName=\($0)"] } ?? [] }

    private static let path = "export PATH=/opt/homebrew/bin:/opt/homebrew/sbin:$PATH;"

    /// Runs a script as root after macOS has asked for the password in its own window: the app never sees it.
    /// The script travels as an argument and never as a file, which could be swapped in between.
    public static func asRoot(_ script: String, arguments: [String] = [], because reason: String) async throws {
        let apple = "do shell script \(appleQuoted(line(script, arguments))) with prompt \(appleQuoted(reason)) with administrator privileges"
        let result = try await run("/usr/bin/osascript", ["-e", apple])
        guard !result.ok else { return }
        // -128: the person pressed Cancel.
        if result.err.contains("(-128)") { throw CancellationError() }
        throw Failure(lastLine(result.err))
    }

    /// Encoded, so no quoting rule on the way can change the script.
    static func line(_ script: String, _ arguments: [String]) -> String {
        "/bin/bash -c \"$(echo \(Data(script.utf8).base64EncodedString()) | /usr/bin/base64 -D)\" setup \(arguments.map(quoted).joined(separator: " "))"
    }

    static func quoted(_ text: String) -> String { "'\(text.replacing("'", with: "'\\''"))'" }

    static func appleQuoted(_ text: String) -> String {
        "\"\(text.replacing("\\", with: "\\\\").replacing("\"", with: "\\\""))\""
    }

    /// The end of a complaint, without addresses, account names or the home folder: they stay out of what
    /// the app shows.
    package static func lastLine(_ text: String) -> String {
        let line = text.split(whereSeparator: \.isNewline).last.map(String.init) ?? "It gave no reason."
        return String(
            line.replacing(/\d{1,3}(\.\d{1,3}){3}/, with: "<address>").replacing(/\/Users\/[^\/\s]+/, with: "~")
                // SSH's user@host. A version after the @ is a Homebrew formula, and stays.
                .replacing(/[^\s@'"(]+@(?!\d+(?:\.\d+)*(?![A-Za-z\d]))/, with: "").prefix(300))
    }
}
