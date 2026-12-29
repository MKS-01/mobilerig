import Foundation
import MobileRigShared
import MobileRigShell
import MobileRigStream

/// `mobilerigd` for this Mac's own simulators and emulators. The app starts it as this user, on loopback, and it ends
/// with the app. It builds nothing. Its keys are its own: this Mac's key for a rig has no part here.
public actor LocalServer {
    public static let shared = LocalServer()
    static let name = "this-mac"
    /// What the app calls itself there.
    static let caller = "mac-app"

    private var process: Process?
    /// The server ends when this closes, so also when the app crashes.
    private var life: Pipe?
    private var link: RigLink?
    private var starting: Task<RigLink, any Error>?

    /// The link to the server, which is started when it is not there.
    public func reach() async throws -> RigLink {
        if let link, process?.isRunning == true { return link }
        // One start, however many ask meanwhile.
        if let starting { return try await starting.value }
        let start = Task { try await self.start() }
        starting = start
        defer { starting = nil }
        return try await start.value
    }

    private func start() async throws -> RigLink {
        guard let program = Bundle.main.url(forResource: "mobilerigd", withExtension: nil, subdirectory: "Rig") else {
            throw Shell.Failure("This copy of the app has no device server. Build it with make app.")
        }
        let folder = URL.homeDirectory.appending(path: ".mobilerig/local"), mine = folder.appending(path: "app")
        for (at, name) in [(folder, Self.name), (mine, Self.caller)] {
            let made = try await Shell.run("/bin/sh", ["-c", RigTrust.identityScript(at.path, name: name, addresses: [Endpoints.Address.loopback])])
            guard made.ok else { throw Shell.Failure("The keys for this Mac's devices could not be made. \(Shell.lastLine(made.err))") }
        }
        func read(_ file: URL) throws -> String { try String(contentsOf: file, encoding: .utf8) }
        let certificate = try read(mine.appending(path: "identity.crt"))
        try Data(certificate.utf8).write(to: folder.appending(path: "peers/\(Self.caller).crt"), options: .atomic)

        let process = Process(), life = Pipe(), said = Pipe()
        process.executableURL = program
        process.arguments = await Self.arguments(home: folder)
        process.currentDirectoryURL = folder
        (process.standardInput, process.standardOutput, process.standardError) = (life, said, FileHandle.nullDevice)
        try process.run()
        // Its first line names the port, a new one each time.
        guard let port = await Self.port(said.fileHandleForReading, of: process.processIdentifier) else {
            process.terminate()
            throw Shell.Failure("The server for this Mac's devices did not start.")
        }
        let link = try RigLink(
            rig: Self.name, host: Endpoints.Address.loopback, port: port, callsign: Self.caller,
            key: read(mine.appending(path: "identity.key")), certificate: certificate, pinned: read(folder.appending(path: "identity.crt")))
        (self.process, self.life, self.link) = (process, life, link)
        return link
    }

    private static func arguments(home: URL) async -> [String] {
        // Nothing is shut down for being idle: Xcode and Android Studio use these devices too.
        var arguments = ["--local", "--home", home.path, "--rig", name, "--port", "0", "--idle-minutes", "0"]
        arguments += ["--sdk", AndroidTools.sdk()]
        if let java = await AndroidTools.java() { arguments += ["--java-home", java] }
        if let xcode = await MacTools.xcode() { arguments += ["--developer-dir", xcode] }
        return arguments
    }

    static func port(in line: String) -> Int? { line.firstMatch(of: /, port (\d{1,5}),/).flatMap { Int($0.1) } }

    /// The read ends only with the program, so one that says nothing in time is ended.
    static func port(_ said: FileHandle, of pid: pid_t, within wait: Duration = .seconds(10)) async -> Int? {
        let timer = Task {
            try await Task.sleep(for: wait)
            kill(pid, SIGKILL)
        }
        defer { timer.cancel() }
        do { for try await line in said.bytes.lines { if let port = port(in: line) { return port } } } catch {}
        return nil
    }
}

/// Where Android's tools are on this Mac.
public enum AndroidTools {
    public static func sdk(environment: [String: String] = ProcessInfo.processInfo.environment, home: URL = .homeDirectory) -> String {
        let usual = home.appending(path: "Library/Android/sdk").path
        let known = [environment["ANDROID_HOME"], usual, "/opt/homebrew/share/android-commandlinetools"].compactMap(\.self)
        return known.first { FileManager.default.fileExists(atPath: "\($0)/platform-tools") } ?? usual
    }

    /// Android Studio's own Java, or the one macOS knows.
    static func java() async -> String? {
        let found = try? await Shell.run("/usr/libexec/java_home", [])
        let known = found?.ok == true ? found?.out.trimmingCharacters(in: .whitespacesAndNewlines) : nil
        return java(known: known) { FileManager.default.isExecutableFile(atPath: "\($0)/bin/java") }
    }

    public static let studio = "/Applications/Android Studio.app"
    static let studioJava = "\(studio)/Contents/jbr/Contents/Home"
    /// Where the server looks when it is told nothing.
    static let homebrewJava = "/opt/homebrew/opt/openjdk@21/libexec/openjdk.jdk/Contents/Home"

    /// With no Java yet, Android Studio's place all the same: the server keeps this until the app quits, and the person
    /// may install Android Studio meanwhile.
    static func java(known: String?, isThere: (String) -> Bool) -> String? {
        if isThere(studioJava) { return studioJava }
        if let known, !known.isEmpty { return known }
        return isThere(homebrewJava) ? nil : studioJava
    }
}
