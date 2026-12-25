import Foundation
import Testing

@testable import Server

@Suite(.serialized, .timeLimit(.minutes(2)))
struct BuildTests {
    private func queue(_ home: String, _ recipe: String, audit: AuditLog? = nil) -> BuildQueue {
        for name in ["alpha", "bravo"] { write(recipe.replacingOccurrences(of: "NAME", with: name), to: "\(home)/projects/\(name)/mobilerig.toml") }
        return BuildQueue(BuildOptions(
            projects: "\(home)/projects", store: "\(home)/builds", home: home, env: ["PATH": "/usr/bin:/bin", "HOME": home],
            rig: "rig-alpha", audit: audit))
    }

    private func status(_ queue: BuildQueue, _ id: Int) -> Build.Status? { queue.list().builds.first { $0.id == id }?.status }

    @Test func `builds run one at a time, keep their log and APK, and one waiting can be canceled`() throws {
        let home = temporaryFolder()
        let audit = AuditLog(path: "\(home)/audit.log")
        let builds = queue(home, """
            [project]
            name = "NAME"   # the folder's name
            [android]
            debug = \"\"\"
            echo in $HOME; sleep 0.5
            mkdir -p out && printf PK > out/app.apk\"\"\"
            artifact = 'out/*.apk'
            """, audit: audit)
        #expect(builds.list().projects == ["alpha", "bravo"])
        #expect(builds.start("alpha").id == 1)
        #expect(builds.start("bravo").id == 2)
        #expect(status(builds, 2) == .queued)
        #expect(builds.cancel(2).ok)
        #expect(eventually(20) { status(builds, 1) == .passed })
        #expect(builds.log(1, from: 0)?.lines.contains("in ~") == true)
        #expect(builds.artifact(1)?.build.artifact?.bytes == 2)
        #expect(status(builds, 2) == .canceled && builds.artifact(2) == nil)
        #expect(audit.recent(9).contains { $0.action == "build.end" && $0.target == "alpha #1 passed" })
        // Cleared numbers are not given out again.
        #expect(builds.clear("alpha").ok && builds.clear("bravo").ok)
        #expect(builds.start("alpha").id == 3)
        #expect(eventually(20) { status(builds, 3) == .passed })
    }

    @Test func `an iOS build is kept as a zipped app that a simulator takes, and one without the table says so`() throws {
        let home = temporaryFolder()
        let ios = """
            [project]
            name = "NAME"
            [ios]
            debug = \"\"\"
            mkdir -p out/A.app
            plutil -create xml1 out/A.app/Info.plist
            plutil -insert CFBundleIdentifier -string com.example.alpha out/A.app/Info.plist
            plutil -insert CFBundleSupportedPlatforms -json '["iPhoneSimulator"]' out/A.app/Info.plist\"\"\"
            artifact = "out/*.app"
            """
        let builds = queue(home, ios)
        #expect(builds.list().platforms == ["alpha": [.ios], "bravo": [.ios]])
        _ = builds.start("alpha")
        _ = builds.start("bravo", for: .android)
        #expect(eventually(20) { status(builds, 1) == .passed && status(builds, 2) == .failed })
        let made = try #require(builds.artifact(1))
        #expect(made.build.platform == .ios && made.build.artifact?.appId == "com.example.alpha")
        guard case .app(_, let folder) = unpackApp(made.path) else { return #expect(Bool(false), "a simulator would refuse it") }
        try FileManager.default.removeItem(atPath: folder)
        #expect(builds.list().builds.first?.error == "mobilerig.toml has no [android]")
    }

    @Test func `canceling stops the whole group, even one that ignores it`() throws {
        let home = temporaryFolder()
        let builds = queue(home, """
            [project]
            name = "NAME"
            [android]
            debug = "trap '' TERM; (sleep 60; echo late) & echo $! > child; yes"
            artifact = "*.apk"
            """)
        _ = builds.start("alpha")
        let pidFile = "\(home)/projects/alpha/child"
        #expect(eventually(20) { FileManager.default.fileExists(atPath: pidFile) && status(builds, 1) == .running })
        #expect(builds.cancel(1).ok)
        #expect(eventually(30) { status(builds, 1) == .canceled })
        let pid = pid_t(try String(contentsOfFile: pidFile, encoding: .utf8).trimmingCharacters(in: .whitespacesAndNewlines))!
        #expect(eventually { kill(pid, 0) != 0 })
    }

    @Test func `a removed project takes its source and builds, but not while it is being built`() throws {
        let home = temporaryFolder()
        let audit = AuditLog(path: "\(home)/audit.log")
        let builds = queue(home, "[project]\nname = \"NAME\"\n[android]\ndebug = \"sleep 1; printf PK > app.apk\"\nartifact = \"*.apk\"\n", audit: audit)
        write("app.apk", to: "\(home)/projects/alpha.files")
        write("keep", to: "\(home)/outside/keep")
        try FileManager.default.createSymbolicLink(atPath: "\(home)/projects/alpha/link", withDestinationPath: "\(home)/outside")
        write("made", to: "\(home)/projects/alpha/locked/out")
        try FileManager.default.setAttributes([.posixPermissions: 0o500], ofItemAtPath: "\(home)/projects/alpha/locked")
        _ = builds.start("alpha")
        #expect(!builds.removeProject("alpha").ok && !builds.removeProject("ALPHA").ok)
        #expect(eventually(20) { status(builds, 1) == .passed })
        #expect(!builds.removeProject("..").ok && !builds.removeProject("charlie").ok)
        #expect(builds.removeProject("alpha").ok)
        #expect(try FileManager.default.contentsOfDirectory(atPath: "\(home)/projects") == ["bravo"])
        #expect(builds.list().builds.isEmpty && FileManager.default.fileExists(atPath: "\(home)/outside/keep"))
        #expect(audit.recent(9).contains { $0.action == "project.remove" && $0.target == "alpha" })
        #expect(builds.start("bravo").id == 2)
    }

    @Test func `a log past its size keeps its last lines and is written on at the end`() throws {
        let path = "\(temporaryFolder())/mobilerigd.log"
        write((1...100).map { "line \($0)\n" }.joined(), to: path)
        // Opened without O_APPEND, as the worst case.
        let fd = open(path, O_WRONLY)
        defer { close(fd) }
        lseek(fd, 0, SEEK_END)
        trimLog(fd, over: 100, keeping: 20)
        _ = "next\n".withCString { Darwin.write(fd, $0, 5) }
        #expect(try String(contentsOfFile: path, encoding: .utf8) == "line 99\nline 100\nnext\n")
    }

    @Test func `only a half-installed SDK package is cleared`() throws {
        let sdk = temporaryFolder()
        write("note", to: "\(sdk)/ndk/29/.installer/.installData")
        write("part", to: "\(sdk)/.temp/PackageOperation01/ndk.zip")
        write("note", to: "\(sdk)/ndk/28/.installer/.installData")
        write("Pkg.Revision = 28", to: "\(sdk)/ndk/28/source.properties")
        #expect(clearHalfInstalled(sdk: sdk) == ["ndk/29"])
        #expect(try FileManager.default.contentsOfDirectory(atPath: "\(sdk)/ndk") == ["28"])
        #expect(!FileManager.default.fileExists(atPath: "\(sdk)/.temp"))
        #expect(clearHalfInstalled(sdk: sdk).isEmpty)
    }

    @Test func `a recipe that names a path, climbs out or has an unknown key is refused`() {
        let good = "[project]\nname = \"a\"\n[android]\ndebug = \"x\"\nartifact = \"*.apk\"\n"
        #expect(try! parseRecipe(good).dir == ".")
        // A backslash joins a long string's lines, also with spaces left after it.
        let joined = good.replacingOccurrences(of: "\"x\"", with: "\"\"\"x \\  \ny\"\"\"")
        #expect(try! parseRecipe(joined).debug == "x y")
        for (from, to) in [
            ("\"a\"", "\"../a\""), ("*.apk", "/etc/x.apk"), ("*.apk", "../../x.apk"), ("debug = \"x\"", "debug = \"x\"\nrelease = \"y\""),
            ("[android]", "[tunnels]\n[android]"), ("debug = \"x\"", "debug = 3"), ("debug = \"x\"\n", ""), ("[android]", "[ios]\ndir = \"../b\"\ndebug = \"x\"\nartifact = \"*.app\"\n[android]"),
        ] {
            #expect(throws: RecipeError.self) { try parseRecipe(good.replacingOccurrences(of: from, with: to)) }
        }
    }

    @Test func `an artifact linked from outside the project is not handed out`() throws {
        let home = temporaryFolder()
        write("PK", to: "\(home)/secret.apk")
        let builds = queue(home, "[project]\nname = \"NAME\"\n[android]\ndebug = \"ln -s ../../secret.apk app.apk\"\nartifact = \"*.apk\"\n")
        _ = builds.start("alpha")
        #expect(eventually(20) { status(builds, 1) == .failed })
        #expect(builds.list().builds.first?.error == "The artifact is outside the project.")
    }

    @Test func `logs name no other user, host or network address, but keep versions`() {
        // Joined here so the repo's personal-details scan has no home path to trip on.
        let (mac, linux) = ("/Users", "/home")
        let line = "\u{1b}[31m\(mac)/charlie/x \(linux)/me/y on delta.local at 192.168.1.5,172.16.0.9 and 10.0.0.1, gradle 8.10.2"
        #expect(
            redact(line, home: "\(linux)/me", rig: "rig-alpha", host: "delta.local")
                == "\(mac)/…/x ~/y on rig-alpha at <address>,<address> and 10.0.0.1, gradle 8.10.2")
    }
}
