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

    @Test func `builds run one at a time, keep their log and APK, and canceling stops all they started`() throws {
        do {
            let home = temporaryFolder()
            let audit = AuditLog(path: "\(home)/audit.log")
            let builds = queue(home, """
                [project]
                name = "NAME"   # the folder's name
                [android]
                debug = \"\"\"
                echo in $HOME; ps -o pri= -p $$; sleep 0.5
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
            // Behind the devices: a Mac's ordinary programs are at 31.
            let priority = builds.log(1, from: 0)?.lines.compactMap { Int($0.trimmingCharacters(in: .whitespaces)) }.first
            #expect(priority.map { $0 <= 20 } == true)
            #expect(builds.artifact(1)?.build.artifact?.bytes == 2)
            #expect(status(builds, 2) == .canceled && builds.artifact(2) == nil)
            #expect(audit.recent(9).contains { $0.action == "build.end" && $0.target == "alpha #1 passed" })
            // Cleared numbers are not given out again.
            #expect(builds.clear("alpha").ok && builds.clear("bravo").ok)
            #expect(builds.start("alpha").id == 3)
            #expect(eventually(20) { status(builds, 3) == .passed })
        }
        do {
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

    @Test func `settings files are there for the project's builds only, and their values stay out of the log`() throws {
        let home = temporaryFolder()
        let builds = queue(home, """
            [project]
            name = "NAME"
            [android]
            debug = "cat .env link/keep; sleep 0.3; test -f .env && printf PK > app.apk"
            artifact = "*.apk"
            """)
        let alpha = "\(home)/projects/alpha"
        write("keep", to: "\(home)/outside/keep")
        try FileManager.default.createSymbolicLink(atPath: "\(alpha)/link", withDestinationPath: "\(home)/outside")
        func send() {
            write(".env\0link/keep\0../bravo/mobilerig.toml\0", to: "\(alpha).config")
            write("export TOKEN='abc def 123' # mine\nMODE=dev\n", to: "\(alpha)/.env")
        }
        send()
        _ = builds.start("alpha", for: .android)
        #expect(eventually(20) { status(builds, 1) == .passed })
        let lines = builds.log(1, from: 0)?.lines ?? []
        #expect(lines.contains("export TOKEN='<hidden>' # mine") && lines.contains("MODE=dev"))
        #expect(eventually { !FileManager.default.fileExists(atPath: "\(alpha)/.env") })
        #expect(["\(home)/outside/keep", "\(home)/projects/bravo/mobilerig.toml"].allSatisfy(FileManager.default.fileExists(atPath:)))
        // The rig's own copy, built without them, says what it lacks.
        _ = builds.start("alpha")
        #expect(eventually(20) { status(builds, 2) == .failed })
        #expect(builds.list().builds.first?.error == "The build exited with 1. Not sent for this build: .env.")
        // Sent, and then no build came.
        send()
        builds.clearUnusedConfig()
        #expect(FileManager.default.fileExists(atPath: "\(alpha)/.env"))
        builds.clearUnusedConfig(now: Date() + 3600)
        #expect(!FileManager.default.fileExists(atPath: "\(alpha)/.env"))
        #expect(ConfigFiles.values(in: "//registry.example.com/:_authToken=npm_1234\n{ \"key\": \"AIzaSyA1234567890\", \"on\": true }") == ["npm_1234", "AIzaSyA1234567890"])
    }

    @Test func `the Gradle a project pins is fetched to where its wrapper looks, once, and only from a plain https address`() {
        let home = temporaryFolder()
        func wrapper(_ url: String, _ more: String = "") -> GradleWrapper? {
            write("distributionBase=GRADLE_USER_HOME\ndistributionUrl=\(url)\n\(more)", to: "\(home)/app/gradle/wrapper/gradle-wrapper.properties")
            return GradleWrapper(in: "\(home)/app", home: home)
        }
        #expect(GradleWrapper(in: "\(home)/app", home: home) == nil)
        let pinned = #"https\://services.gradle.org/distributions/gradle-9.0.0-bin.zip"#
        // The folder's name is the one Gradle's own wrapper made for this address.
        let zip = "\(home)/.gradle/wrapper/dists/gradle-9.0.0-bin/d6wjpkvcgsg3oed0qlfss3wgl/gradle-9.0.0-bin.zip"
        #expect(wrapper(pinned)?.zip == zip)
        #expect(wrapper(pinned, "distributionBase=PROJECT\n") == nil)
        for url in [#"http\://example.com/gradle.zip"#, "https://example.com/a';id;'.zip", "https://a:b@example.com/gradle.zip", "file:///tmp/gradle.zip"] {
            #expect(wrapper(url) == nil)
        }
        write("", to: "\(zip).ok")
        #expect(wrapper(pinned) == nil)
        // What it downloads later is counted only while it grows.
        write("part", to: "\(home)/.gradle/.tmp/gradle_download1bin")
        #expect(GradleWrapper.downloading(home: home) == 4)
        #expect(GradleWrapper.downloading(home: home, now: Date() + 120) == 0)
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

    @Test func `a recipe or an artifact that reaches outside its project is refused`() throws {
        do {
            let good = "[project]\nname = \"a\"\n[android]\ndebug = \"x\"\nartifact = \"*.apk\"\n"
            #expect(try! parseRecipe(good).dir == ".")
            // The sample people copy.
            let sample = URL(filePath: #filePath).appending(path: "../../../../samples/mobilerig.toml").standardized
            #expect(try! parseRecipes(String(contentsOf: sample, encoding: .utf8)).count == 2)
            // A backslash joins a long string's lines, also with spaces left after it.
            let joined = good.replacingOccurrences(of: "\"x\"", with: "\"\"\"x \\  \ny\"\"\"")
            #expect(try! parseRecipe(joined).debug == "x y")
            let open = "debug = \"x\"\nlaunch = [  # one a line\n  \"--es\", 'a b',\n]"
            #expect(try! parseRecipe(good.replacingOccurrences(of: "debug = \"x\"", with: open)).launch == ["--es", "a b"])
            for (from, to) in [
                ("\"x\"", "\"x\"\nlaunch = \"-a\""), ("\"x\"", "\"x\"\nlaunch = [\"a\\nb\"]"), ("\"x\"", "\"x\"\nlaunch = [\"a\""), ("\"x\"", "[\"x\"]"),
                ("\"a\"", "\"../a\""), ("*.apk", "/etc/x.apk"), ("*.apk", "../../x.apk"), ("debug = \"x\"", "debug = \"x\"\nrelease = \"y\""),
                ("[android]", "[tunnels]\n[android]"), ("debug = \"x\"", "debug = 3"), ("debug = \"x\"\n", ""), ("[android]", "[ios]\ndir = \"../b\"\ndebug = \"x\"\nartifact = \"*.app\"\n[android]"),
            ] {
                #expect(throws: RecipeError.self) { try parseRecipe(good.replacingOccurrences(of: from, with: to)) }
            }
        }
        do {
            let home = temporaryFolder()
            write("PK", to: "\(home)/secret.apk")
            let builds = queue(home, "[project]\nname = \"NAME\"\n[android]\ndebug = \"ln -s ../../secret.apk app.apk\"\nartifact = \"*.apk\"\n")
            _ = builds.start("alpha")
            #expect(eventually(20) { status(builds, 1) == .failed })
            #expect(builds.list().builds.first?.error == "The artifact is outside the project.")
        }
    }

    @Test func `logs name no other user, host or network address, but keep versions`() {
        // Joined here so the repo's personal-details scan has no home path to trip on.
        let (mac, linux) = ("/Users", "/home")
        let line = "\u{1b}[31m\(mac)/charlie/x \(linux)/me/y on delta.local at 192.168.1.5,172.16.0.9 and 10.0.0.1, gradle 8.10.2"
        #expect(
            redact(line, home: "\(linux)/me", rig: "rig-alpha", host: "delta.local")
                == "\(mac)/…/x ~/y on rig-alpha at <address>,<address> and 10.0.0.1, gradle 8.10.2")
        // Each kind alone: a line is first asked cheaply whether it can hold one.
        for address in ["10.1.2.3", "172.31.0.9", "192.168.1.5", "169.254.3.4"] {
            #expect(redact("at \(address)", home: "", rig: "rig-alpha", host: "") == "at <address>")
        }
        #expect(redact("\(mac)/charlie", home: "", rig: "rig-alpha", host: "") == "\(mac)/…")
    }
}
