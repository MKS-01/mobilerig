import Foundation

/// Turns this Mac into a rig: what needs a person first, then steps that run by themselves. Each step
/// looks before it changes anything, so all of it can run again.
public struct RigSetup: Sendable {
    public static let service = "io.github.mks-01.mobilerig.mobilerigd"
    /// Only root can write here, which is why the server is not somewhere any account can create first.
    private static let support = "/Library/Application Support/MobileRig"
    static let shared = "\(support)/server"
    static let server = "\(shared)/mobilerigd"
    static let sdk = "/opt/homebrew/share/android-commandlinetools"
    private static let java = "/opt/homebrew/opt/openjdk@21/libexec/openjdk.jdk/Contents/Home"
    private static let java17 = "/opt/homebrew/opt/openjdk@17/libexec/openjdk.jdk/Contents/Home"
    private static let image = "system-images;android-36;google_apis_playstore;arm64-v8a"
    private static let toolsStatus = "\(support)/tools.status"
    /// The installer as the process list shows it.
    static let toolsCommand = "/bin/bash \(support)/tools.sh"
    /// The version and bytes that server/Sources/Server/Phones.swift pins.
    package static let scrcpy = "5.1"
    package static let scrcpySum = "7adb82c9634e015df3b34d7eef44a2a0fde4cd2a5d302a886e438e47f15c1739"
    package static let scrcpyURL = "https://github.com/Genymobile/scrcpy/releases/download/v\(scrcpy)/scrcpy-server-v\(scrcpy)"
    static let port: UInt16 = 7412

    /// Where the app keeps system.sh and mobilerigd.
    let parts: URL
    let rig: String
    public init(parts: URL, rig: String) { (self.parts, self.rig) = (parts, rig) }

    // MARK: What needs a person

    /// What runs as root, for the person to read first.
    public var systemScript: String { (try? String(contentsOf: parts.appending(path: "system.sh"), encoding: .utf8)) ?? "" }

    public func isSystemReady() async -> Bool {
        guard await Bridge.state().address != nil else { return false }
        // Failed or cut short: the person is asked again, and the script starts the download again.
        switch await Self.toolsNow() {
        case .failed, .stopped: return false
        case .done, .going: break
        }
        let folder = Shell.quoted(Self.shared)
        let line = "sudo -n -u _mobilerig /usr/bin/true && \(Self.serviceStartsServer) && test -d \(folder) && test -O \(folder)"
        return (try? await Shell.script(line).ok) ?? false
    }

    /// An earlier version's service started another program: only the root script can change that.
    private static var serviceStartsServer: String {
        "grep -qF \(Shell.quoted("<string>\(server)</string>")) /Library/LaunchDaemons/\(service).plist"
    }

    // MARK: The big downloads

    /// Where the installer that the root script leaves behind has got to.
    public enum Tools: Sendable, Equatable {
        case done, going(String), failed(String)
        /// Never started, or gone without saying how it ended.
        case stopped
    }

    static func tools(status: String?, commands: String) -> Tools {
        let status = status?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        if status == "done" { return .done }
        if status.hasPrefix("failed: ") { return .failed(String(status.dropFirst(8))) }
        return commands.split(separator: "\n").contains { $0 == toolsCommand } ? .going(status) : .stopped
    }

    public static func toolsNow() async -> Tools {
        // The processes first: an installer writes how it ended before it exits.
        let commands = (try? await Shell.run("/bin/ps", ["-axww", "-o", "command="]).out) ?? ""
        return tools(status: try? String(contentsOfFile: toolsStatus, encoding: .utf8), commands: commands)
    }

    /// Throws `CancellationError` when the person closes macOS's password window.
    public func prepareSystem() async throws {
        let script = systemScript
        guard !script.isEmpty else { throw Shell.Failure("This copy of the app has no setup script. Build it again with make app.") }
        try await Shell.asRoot(script, arguments: [NSUserName(), Bridge.rigAddress, rig],
            because: "MobileRig wants to prepare this Mac to run devices and builds.")
    }

    // MARK: What runs by itself

    public struct Step: Identifiable, Sendable, Equatable, Codable {
        public enum State: String, Sendable, Codable { case waiting, going, done, failed }
        public let id: String
        public let title: String
        public var state = State.waiting
        /// How far it is, 0 to 1, when the tool says so.
        public var part: Double?
        /// What it is doing, or why it failed.
        public var detail: String?
        public init(id: String, title: String, state: State = .waiting, part: Double? = nil, detail: String? = nil) {
            (self.id, self.title, self.state, self.part, self.detail) = (id, title, state, part, detail)
        }
    }

    public static let steps = [
        Step(id: "tools", title: "Developer tools"),
        Step(id: "android", title: "Android tools"),
        Step(id: "emulator", title: "Emulator and Android 16"),
        Step(id: "mirroring", title: "Phone mirroring"),
        Step(id: "server", title: "Rig server, starts with the rig"),
        Step(id: "check", title: "Final check"),
    ]

    /// How far a step is, said from inside it.
    typealias Tell = @Sendable (_ part: Double?, _ detail: String?) -> Void

    /// Runs the steps in order and stops at the first that fails. Each change is also written to a file
    /// that the paired Mac reads over SSH.
    public func run(mayAsk: Bool, changed: @escaping @Sendable ([Step]) -> Void) async -> Bool {
        let board = Board(steps: Self.steps, file: Self.progressFile, changed: changed)
        for step in Self.steps {
            await board.set(step.id) { $0.state = .going }
            do {
                try await perform(step.id, mayAsk) { part, detail in
                    Task { await board.set(step.id) { if $0.state == .going { ($0.part, $0.detail) = (part, detail) } } }
                }
                try Task.checkCancellation()
                await board.set(step.id) { $0 = Step(id: step.id, title: step.title, state: .done) }
            } catch {
                let isPaused = Task.isCancelled || error is CancellationError
                await board.set(step.id) {
                    $0 = Step(id: step.id, title: step.title, state: isPaused ? .waiting : .failed, detail: isPaused ? nil : error.localizedDescription)
                }
                return false
            }
        }
        return true
    }

    private actor Board {
        var steps: [Step]
        let file: URL
        let changed: @Sendable ([Step]) -> Void
        init(steps: [Step], file: URL, changed: @escaping @Sendable ([Step]) -> Void) {
            (self.steps, self.file, self.changed) = (steps, file, changed)
        }

        func set(_ id: String, _ change: @Sendable (inout Step) -> Void) {
            guard let index = steps.firstIndex(where: { $0.id == id }) else { return }
            let before = steps[index]
            change(&steps[index])
            guard steps[index] != before else { return }
            changed(steps)
            try? FileManager.default.createDirectory(
                at: file.deletingLastPathComponent(), withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
            try? JSONEncoder().encode(steps).write(to: file, options: .atomic)
        }
    }

    private func perform(_ id: String, _ mayAsk: Bool, _ tell: @escaping Tell) async throws {
        switch id {
        case "tools": try await tools(mayAsk, tell)
        case "android": try await android(tell)
        case "emulator": try await emulator(tell)
        case "mirroring": try await mirroring()
        case "server": try await installServer()
        default: try await check(tell)
        }
    }

    @discardableResult
    private func must(_ line: String, heard: (@Sendable (String) -> Void)? = nil) async throws -> String {
        let result = try await Shell.script(line, heard: heard)
        try Task.checkCancellation()
        guard result.ok else { throw Shell.Failure(Shell.lastLine(result.err.isEmpty ? result.out : result.err)) }
        return result.out
    }

    private func holds(_ line: String) async -> Bool { (try? await Shell.script(line).ok) ?? false }

    /// The command line tools and Homebrew come from the root script, which goes on after it has returned.
    private func tools(_ mayAsk: Bool, _ tell: @escaping Tell) async throws {
        // Try again after a failure, or after a restart cut it short: the root script starts it again.
        switch await Self.toolsNow() {
        case .failed, .stopped: if mayAsk { try await prepareSystem() }
        // Something the root script made is gone: it is run again, which changes only that.
        case .done: if mayAsk, !(await isSystemReady()) { try await prepareSystem() }
        case .going: break
        }
        waiting: while true {
            switch await Self.toolsNow() {
            case .done: break waiting
            case .failed(let why): throw Shell.Failure(why)
            case .stopped: throw Shell.Failure("The download stopped before it finished.")
            case .going(let what): tell(nil, what)
            }
            try await Task.sleep(for: .seconds(2))
        }
        let wanted = [("bun", "oven-sh/bun/bun"), ("rsync", "rsync"), ("openjdk@17", "openjdk@17"), ("openjdk@21", "openjdk@21"),
            ("macmon", "macmon")]
        let have = Set(try await Shell.script("brew list --versions").out.split(separator: "\n").compactMap { $0.split(separator: " ").first.map(String.init) })
        // Only what is missing: brew would upgrade whatever else is named.
        let missing = wanted.filter { !have.contains($0.0) }
        for (index, item) in missing.enumerated() {
            tell(Double(index) / Double(missing.count), item.0)
            try await must("HOMEBREW_NO_AUTO_UPDATE=1 NONINTERACTIVE=1 brew install \(item.1)")
        }
    }

    private func android(_ tell: @escaping Tell) async throws {
        if !(await holds("brew list --cask android-commandlinetools")) {
            try await must("HOMEBREW_NO_AUTO_UPDATE=1 NONINTERACTIVE=1 brew install --cask android-commandlinetools")
        }
        for (name, hash) in AndroidTerms.accepted() {
            try await must("mkdir -p \(Self.sdk)/licenses && { test -s \(Self.sdk)/licenses/\(name) || printf '\\n%s' \(hash) > \(Self.sdk)/licenses/\(name); }")
        }
        if !(await holds("test -x \(Self.sdk)/platform-tools/adb")) { try await sdkmanager("platform-tools", tell) }
        // Builds have an SDK of their own, which Gradle may write to, with the terms accepted here.
        let settings = [
            "org.gradle.java.installations.paths=\(Self.java17),\(Self.java)",
            // An idle Gradle holds GBs that the memory limit does not count.
            "org.gradle.daemon.idletimeout=600000",
        ]
        try await must(
            "tar -C \(Self.sdk) -cf - licenses | (cd /tmp && \(RigTrust.asMobileRig) sh -c 'umask 077; mkdir -p /var/mobilerig/android-sdk && tar -C /var/mobilerig/android-sdk -xf -')")
        let file = "/var/mobilerig/.gradle/gradle.properties"
        let drop = settings.map { "-e \"/^\($0.prefix(while: { $0 != "=" }))=/d\"" }.joined(separator: " ")
        try await must(
            "\(RigTrust.asMobileRig) sh -c 'umask 077; mkdir -p /var/mobilerig/.gradle && touch \(file) && sed -i \"\" \(drop) \(file) && printf \"%s\\n\" \(settings.map { "\"\($0)\"" }.joined(separator: " ")) >> \(file)'")
    }

    private func emulator(_ tell: @escaping Tell) async throws {
        if !(await holds("test -x \(Self.sdk)/emulator/emulator")) { try await sdkmanager("emulator", tell) }
        if !(await holds("test -e \(Self.sdk)/\(Self.image.replacing(";", with: "/"))/system.img")) { try await sdkmanager(Self.image, tell) }
        // A first device to boot, unless there is one.
        let avds = "/var/mobilerig/.android/avd"
        guard !(await holds("\(RigTrust.asMobileRig) sh -c 'ls \(avds)/*.avd >/dev/null 2>&1'")) else { return }
        let avdmanager = try await must("readlink -f \"$(command -v avdmanager)\"").trimmingCharacters(in: .whitespacesAndNewlines)
        try await must(
            "\(RigTrust.asMobileRig) env HOME=/var/mobilerig ANDROID_AVD_HOME=\(avds) ANDROID_HOME=\(Self.sdk) JAVA_HOME=\(Self.java) "
                + "sh -c 'mkdir -p \(avds) && echo no | \"$0\" create avd -n Pixel_8 -d pixel_8 -k \"\(Self.image)\"' \(Shell.quoted(avdmanager))")
    }

    private func sdkmanager(_ package: String, _ tell: @escaping Tell) async throws {
        // Without a yes: terms that were not accepted in the app stop it here.
        try await must("JAVA_HOME=\(Self.java) sdkmanager --sdk_root=\(Self.sdk) \"\(package)\"") { text in
            guard let percent = text.matches(of: /(\d{1,3})%/).last.flatMap({ Double($0.1) }) else { return }
            tell(min(percent / 100, 1), "\(Int(percent)) %")
        }
    }

    private func mirroring() async throws {
        let file = "/opt/homebrew/share/mobilerig/scrcpy-server-v\(Self.scrcpy).jar"
        guard !(await holds("test \"$(shasum -a 256 \(file) | cut -d' ' -f1)\" = \(Self.scrcpySum)")) else { return }
        // Compared before it moves into place: no other bytes get in.
        try await must(
            "mkdir -p /opt/homebrew/share/mobilerig && t=$(mktemp) && curl -fsSL -o \"$t\" \(Self.scrcpyURL) && "
                + "test \"$(shasum -a 256 \"$t\" | cut -d' ' -f1)\" = \(Self.scrcpySum) && mv \"$t\" \(file) && chmod 644 \(file)")
    }

    private func installServer() async throws {
        guard FileManager.default.fileExists(atPath: parts.appending(path: "mobilerigd").path) else {
            throw Shell.Failure("This copy of the app has no mobilerigd. Build it again with make app.")
        }
        guard await holds(Self.serviceStartsServer) else {
            throw Shell.Failure("The rig still starts its old server. Allow the setup step again, with the password.")
        }
        let (from, to) = (Shell.quoted(parts.path), Shell.quoted(Self.shared))
        // The same copy again, as when a second Mac pairs, must not cut off the first one's stream.
        guard !(await holds("cmp -s \(from)/mobilerigd \(to)/mobilerigd")) else { return }
        try await must(Self.copyLine(from: parts.path, to: Self.shared))
        // launchd starts it again with the new copy. It may not be running yet.
        _ = try? await Shell.script("\(RigTrust.asMobileRig) pkill -f \(Shell.quoted(Self.server))")
    }

    /// Written beside its place and moved in, so the rig never starts half a server. An earlier
    /// version's two files go with it.
    static func copyLine(from: String, to: String) -> String {
        let (from, to) = (Shell.quoted(from), Shell.quoted(to))
        return "cp \(from)/mobilerigd \(to)/.mobilerigd && chmod 755 \(to)/.mobilerigd && mv \(to)/.mobilerigd \(to)/mobilerigd && rm -f \(to)/mobilerigd.js \(to)/mobilerig-helper"
    }

    /// The server starts once a Mac's certificate is there, which that Mac brings when it hears this far.
    private func check(_ tell: @escaping Tell) async throws {
        for _ in 0..<150 {
            if await holds("nc -z -G 2 \(Bridge.rigAddress) \(Self.port)") { return }
            tell(nil, "waiting for your Mac")
            try await Task.sleep(for: .seconds(2))
        }
        throw Shell.Failure("The rig server did not start. Its log is /var/mobilerig/mobilerigd.log.")
    }

    /// Macs whose certificate the rig holds.
    public static func pairedMacs() async -> [String] {
        let list = (try? await Shell.script("\(RigTrust.asMobileRig) ls \(RigTrust.rigHome)/peers").out) ?? ""
        return list.split(separator: "\n").filter { $0.hasSuffix(".crt") }.map { String($0.dropLast(4)) }.filter(Pairing.isCallsign)
    }

    /// What each paired Mac calls itself, by callsign, once it has told the server.
    public static func macNames() async -> [String: String] {
        let kept = (try? await Shell.script("\(RigTrust.asMobileRig) cat \(RigTrust.rigHome)/names.json").out) ?? ""
        return (try? JSONDecoder().decode([String: String].self, from: Data(kept.utf8))) ?? [:]
    }

    public static func isServerUp() async -> Bool {
        (try? await Shell.run("/usr/bin/nc", ["-z", "-G", "2", Bridge.rigAddress, "\(port)"]).ok) ?? false
    }

    // MARK: What the paired Mac sees

    static let progressFile = URL.homeDirectory.appending(path: ".mobilerig/setup.json")
    private static let confirmedFile = URL.homeDirectory.appending(path: ".mobilerig/confirmed")

    /// Whether the person has confirmed on the Mac.
    public static func isConfirmed() -> Bool { FileManager.default.fileExists(atPath: confirmedFile.path) }
    /// Before pairing opens: what an earlier pairing left says nothing about this one.
    public static func forgetConfirmation() {
        for file in [confirmedFile, progressFile] { try? FileManager.default.removeItem(at: file) }
    }

    /// Run on the Mac: tells the rig that the person said yes.
    public static func confirm(on rig: String) async throws {
        let result = try await Shell.ssh(rig, "umask 077; mkdir -p ~/.mobilerig && touch ~/.mobilerig/confirmed")
        guard result.ok else { throw Shell.Failure("Paired, but SSH to \(rig) does not work yet. \(Shell.lastLine(result.err))") }
    }

    /// Run on the Mac: how far the rig is. Nil before it has started.
    public static func progress(on rig: String) async throws -> [Step]? {
        let result = try await Shell.ssh(rig, "head -c 20000 ~/.mobilerig/setup.json 2>/dev/null || true")
        guard result.ok else { throw Shell.Failure("\(rig) is not answering.") }
        return try? JSONDecoder().decode([Step].self, from: Data(result.out.utf8))
    }

    /// Run on the Mac: whether there is a user on the rig to hold certificates.
    public static func canPin(on rig: String) async -> Bool {
        (try? await Shell.ssh(rig, "cd /tmp && \(RigTrust.asMobileRig) /usr/bin/true").ok) ?? false
    }
}
