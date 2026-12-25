import Foundation
import Testing

@testable import MobileRigTools

struct ToolsTests {
    private func folder() throws -> URL {
        // The real path, as macOS gives it for a program's folder.
        let made = URL.temporaryDirectory.appending(path: "tools-\(UUID().uuidString)")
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
    }
}
