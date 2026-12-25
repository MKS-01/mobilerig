import Foundation
import MobileRigSetup
import Testing

@testable import MobileRigTools

struct ToolsTests {
    private func folder(in parent: URL = .temporaryDirectory) throws -> URL {
        // The real path, as macOS gives it for a program's folder.
        let made = parent.appending(path: "tools-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: made, withIntermediateDirectories: true)
        return URL(filePath: try #require(made.path.withCString { realpath($0, nil) }.map { String(cString: $0) }))
    }

    private func write(_ text: String, _ file: URL) throws {
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(text.utf8).write(to: file)
    }

    @Test func toolsAreToldFromTheirCommand() {
        #expect(Tool.of(program: "/opt/homebrew/bin/node", arguments: ["node", "/x/alpha/node_modules/.bin/react-native", "start"]) == .metro)
        #expect(Tool.of(program: "/opt/homebrew/bin/node", arguments: ["node", "/x/alpha/node_modules/expo/bin/cli", "start"]) == .expo)
        // A project's name is not its tool.
        #expect(Tool.of(program: "/opt/homebrew/bin/node", arguments: ["node", "/x/metro-times/server.js"]) == .other("node"))
        #expect(Listeners.lastBuild(in: "a currentDir=/x/alpha}\nb currentDir=/x/bravo}. more") == "/x/bravo")
    }

    /// A program of our own: found with its port and project, left alone when it is not the one meant, then stopped.
    @Test func aListenerIsFoundAndStopped() async throws {
        let home = try folder()
        defer { try? FileManager.default.removeItem(at: home) }
        let project = home.appending(path: "alpha")
        try write("{}", project.appending(path: "package.json"))
        let program = Process(), said = Pipe()
        program.executableURL = URL(filePath: "/usr/bin/perl")
        program.currentDirectoryURL = project
        program.arguments = ["-MIO::Socket::INET", "-e", "$|=1; for (38211..38299) { last if $s=IO::Socket::INET->new(Listen=>1,LocalAddr=>'127.0.0.1',LocalPort=>$_) } print $s->sockport; sleep 60"]
        program.standardOutput = said
        try program.run()
        defer { program.terminate() }
        let port = try #require(Int(String(decoding: said.fileHandleForReading.availableData, as: UTF8.self)))
        let found = try #require(Listeners.info(program.processIdentifier).flatMap { Listeners.listener(program.processIdentifier, $0, home: home) })
        #expect(found.ports == [port] && found.project?.lastPathComponent == "alpha" && found.isDevTool)

        let another = Listener(pid: found.pid, started: .distantPast, ports: [port], tool: found.tool, project: nil, memoryBytes: 0, isApp: false)
        _ = await Listeners.stop(another, force: true)
        #expect(program.isRunning)
        #expect(await Listeners.stop(found))
    }

    @Test func onlyWhatABuildMadeIsCleared() async throws {
        let root = try folder()
        defer { try? FileManager.default.removeItem(at: root) }
        let alpha = root.appending(path: "alpha"), kept = root.appending(path: "kept")
        try write("", alpha.appending(path: "settings.gradle.kts"))
        try write("", alpha.appending(path: "app/build.gradle.kts"))
        try write("made", alpha.appending(path: "app/build/out.apk"))
        // Not beside a build script, so not a build's.
        try write("mine", alpha.appending(path: "docs/build/notes.txt"))
        try write("mine", kept.appending(path: "file"))
        try FileManager.default.createSymbolicLink(at: alpha.appending(path: "app/.cxx"), withDestinationURL: kept)

        let found = await Caches.projects(under: root, home: root)
        let cache = try #require(found.first)
        #expect(found.count == 1 && cache.folders.map(\.lastPathComponent) == ["build"])

        // As the port list finds it for a project whose native half is in `android`.
        try write("{}", alpha.appending(path: "package.json"))
        try write("", alpha.appending(path: "android/settings.gradle"))
        let working = Listeners.project(of: alpha.appending(path: "android"), home: root)
        #expect(working?.lastPathComponent == "alpha" && !Caches.isNear(working, kept))
        let gradle = Listener(pid: 1, started: .now, ports: [1], tool: .gradle, project: working, memoryBytes: 0, isApp: false)
        await #expect(throws: Caches.Problem.self) { try await Caches.clear(cache, running: [gradle], home: root) }

        func git(_ arguments: String...) throws {
            let git = Process()
            (git.executableURL, git.arguments) = (URL(filePath: "/usr/bin/git"), ["-C", alpha.path] + arguments)
            try git.run()
            git.waitUntilExit()
        }
        try git("init", "-q")
        try git("add", "-f", "app/build/out.apk")
        await #expect(throws: Caches.Problem.self) { try await Caches.clear(cache, running: [], home: root) }
        #expect(FileManager.default.fileExists(atPath: alpha.appending(path: "app/build/out.apk").path))

        try git("rm", "-q", "--cached", "app/build/out.apk")
        // New and not ignored: it may be a person's.
        await #expect(throws: Caches.Problem.self) { try await Caches.clear(cache, running: [], home: root) }
        try write("app/build/\n", alpha.appending(path: ".gitignore"))
        try await Caches.clear(cache, running: [], home: root)
        #expect(!FileManager.default.fileExists(atPath: alpha.appending(path: "app/build").path))
        #expect(FileManager.default.fileExists(atPath: alpha.appending(path: "docs/build/notes.txt").path))
        #expect(FileManager.default.fileExists(atPath: kept.appending(path: "file").path))

        // Android Studio keeps Local History beside what it can make again.
        let studio = root.appending(path: "Library/Caches/Google/AndroidStudio1.1")
        for name in ["index/a", "caches/a", "LocalHistory/a"] { try write("text", studio.appending(path: name)) }
        let shared = await Caches.shared(home: root, temporary: root)
        #expect(shared.flatMap(\.folders).map(\.lastPathComponent) == ["index"])
    }

    @Test func quickRunReadsWhatItsAppSays() throws {
        #expect(QuickRun.event("DROIDSIM-RUN window window=414x921 resizable=true title=Alpha One") == .title("Alpha One"))
        #expect(QuickRun.event("DROIDSIM-RUN bound pkg=com.example.alpha process=x uid=10000 pid=1048 providers=1") == .began(1048))
        let line = try #require(QuickRun.log("12-25 22:35:22.533  9162 857052 E AndroidRuntime: bad: thing"))
        #expect(line.level == .error && line.tag == "AndroidRuntime" && line.pid == 9162 && line.msg == "bad: thing")
        // The same code means a crash only once the app had begun.
        let why = QuickRun.problem("droidsim: /x/alpha.apk: not an APK (an APK is what a build makes, e.g. app/x.apk)")
        #expect(QuickRun.ending(1, hasBegun: true, problem: why) == .crashed)
        #expect(QuickRun.ending(1, hasBegun: false, problem: why) == .failed("Not an APK."))
        #expect(QuickRun.ending(137, hasBegun: true, problem: nil) == .killed)
        #expect(!QuickRun.hasSimulator("1.0.15985488") && QuickRun.hasSimulator("1.1.17205650"))
    }

    /// Its picture comes from the app under test, through memory both can write.
    @Test func droidPicturesRefuseWhatCannotBeAPicture() {
        #expect(DroidPictures.picture([1, 2, 2400, 1080])?.slot == 2)
        for bad in [[1, 3, 1080, 2400], [1, -1, 1080, 2400], [1, 0, 0, 10], [1, 0, -5, 10], [1, 0, 4096, 4096], [7, 0, 10, 10], [1, 0]] {
            #expect(DroidPictures.picture(bad) == nil, "\(bad)")
        }
    }

    /// The security of droidsim: its app gets its own .apk and data, and nothing else of this Mac's.
    @Test func quickRunKeepsAnAppFromFilesAndPrograms() async throws {
        // Not in the temporary folder, where the rules let an app write.
        let home = try folder(in: URL(filePath: "/Users/Shared"))
        defer { try? FileManager.default.removeItem(at: home) }
        let apk = home.appending(path: "Desktop/alpha.apk"), key = home.appending(path: ".android/adbkey")
        let mine = home.appending(path: ".apksim/run/mine/x"), others = home.appending(path: ".apksim/run/other/x")
        for file in [apk, key, mine, others] { try write("text", file) }
        // Outside the home folder too: a program there would later run without the sandbox.
        let outside = "/Users/Shared/mobilerig-\(UUID().uuidString)"
        try write("text", URL(filePath: outside))
        defer { try? FileManager.default.removeItem(atPath: outside) }
        let bystander = Process()
        (bystander.executableURL, bystander.arguments) = (URL(filePath: "/bin/sleep"), ["60"])
        try bystander.run()
        defer { bystander.terminate() }
        // A terminal someone may be typing in.
        let terminal = posix_openpt(O_RDWR | O_NOCTTY)
        defer { close(terminal) }
        #expect(grantpt(terminal) == 0 && unlockpt(terminal) == 0)
        let typing = String(cString: try #require(ptsname(terminal)))
        // What an app has no program for, to try the rules with.
        let tools = ["/bin/cat", "/usr/bin/touch", "/bin/kill", "/usr/bin/defaults", "/usr/bin/security", "/usr/bin/nc", "/bin/dd", "/usr/bin/pgrep"]
        let open = QuickRun.rules + "(allow process-exec* \(tools.map { "(literal \"\($0)\")" }.joined()))"
        func attempt(_ command: [String], in home: URL = home, rules: String) async throws -> Bool {
            let all = QuickRun.confined(command, home: home.path, cli: "/none", apk: apk.path, instance: "mine", rules: rules)
            return try await Shell.run(all[0], Array(all.dropFirst())).ok
        }
        for allowed in [["/bin/cat", apk.path], ["/usr/bin/touch", mine.path]] { #expect(try await attempt(allowed, rules: open), "\(allowed)") }
        for refused in [
            ["/bin/cat", key.path], ["/bin/cat", others.path], ["/usr/bin/touch", others.path], ["/usr/bin/touch", apk.path],
            ["/usr/bin/touch", home.appending(path: ".zshrc").path], ["/usr/bin/touch", outside],
            ["/bin/kill", "-0", "\(bystander.processIdentifier)"],
            ["/bin/dd", "if=\(typing)", "count=0"], ["/bin/dd", "if=/dev/null", "of=\(typing)"],
            // Another program's arguments, which come with its environment.
            ["/usr/bin/pgrep", "-f", "sleep 60"],
            ["/usr/bin/security", "list-keychains"], ["/usr/bin/nc", "-z", "-w", "2", "127.0.0.1", "5037"],
        ] { #expect(try await !attempt(refused, rules: open), "\(refused)") }
        // Settings are read from the real home folder, whatever home the rules are given.
        #expect(try await !attempt(["/usr/bin/defaults", "read", "com.apple.finder"], in: .homeDirectory, rules: open))
        #expect(try await !attempt(["/bin/cat", apk.path], rules: QuickRun.rules))
    }
}
