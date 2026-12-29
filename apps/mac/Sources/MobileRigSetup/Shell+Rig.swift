import Foundation
import MobileRigShared
import MobileRigShell
import Synchronization

/// What only setting up and reaching a rig needs: the rig's own shell, and a script run as root here.
extension Shell {
    /// A line of shell on the rig, over the SSH link that pairing set up. Never asks for anything.
    public static func ssh(_ rig: String, _ line: String, input: String? = nil) async throws -> Result {
        try await run("/usr/bin/ssh", ["-T", "-o", "BatchMode=yes", "-o", "ConnectTimeout=5"] + alive + way + [rig, "\(path) \(line)"], input: input)
    }

    /// Gives up 15 seconds after the cable is pulled; ssh itself would wait for minutes.
    static let alive = ["-o", "ServerAliveInterval=5", "-o", "ServerAliveCountMax=3"]

    private static let wireless = Mutex<String?>(nil)

    /// The rig's name on Wi-Fi while the cable is out, or nil for the cable. ssh checks the same host key either way.
    public static func reachRig(at host: String?) { wireless.withLock { $0 = host } }

    /// Said on the command line, which wins over anything ~/.ssh/config says.
    static var way: [String] { ["-o", "HostName=\(wireless.withLock { $0 } ?? Endpoints.Address.rig)"] }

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
}
