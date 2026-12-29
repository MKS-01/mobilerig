import CryptoKit
import Foundation
import MobileRigShared
import MobileRigShell
import MobileRigStream
import Synchronization

/// One Android app as a program on this Mac, with no emulator: Google's `apksim`, part of the Android CLI from 1.1.
/// The app is not in a virtual device, so it runs in a macOS sandbox of ours (`rules`).
public enum QuickRun {
    public enum Tools: Sendable, Equatable {
        /// No Android CLI.
        case missing
        /// One without `apksim`, or its download is not there yet.
        case toDownload(cli: String)
        case ready(cli: String)
    }

    public enum Event: Sendable, Equatable {
        case title(String)
        /// Its own program, which the launcher started.
        case began(pid_t)
        case shown
    }

    public enum Ending: Sendable, Equatable {
        case finished, crashed, frozen
        /// By something else than itself, such as macOS when memory ran out.
        case killed
        case failed(String)
    }

    // MARK: Google's part

    @concurrent public static func tools(home: URL = .homeDirectory) async -> Tools {
        let places = [home.appending(path: ".local/bin/android").path, "/opt/homebrew/bin/android", "/usr/local/bin/android"]
        guard let cli = places.first(where: FileManager.default.isExecutableFile) else { return .missing }
        // It unpacks itself on its first run after an update, which the sandbox would refuse.
        guard let said = try? await Shell.run(cli, ["--version"]), said.ok, let version = said.out.split(whereSeparator: \.isWhitespace).last,
            hasSimulator(version)
        else { return .toDownload(cli: cli) }
        let program = home.appending(path: ".android/cli/packs/\(version)/apksim/bin/apksim")
        return FileManager.default.isExecutableFile(atPath: program.path) ? .ready(cli: cli) : .toDownload(cli: cli)
    }

    static func hasSimulator(_ version: Substring) -> Bool {
        let parts = version.split(separator: ".").compactMap { Int($0) }
        return parts.count >= 2 && (parts[0], parts[1]) >= (1, 1)
    }

    /// Updates the Android CLI when it is too old, then has it fetch `apksim`. Nil when done, else why not.
    @concurrent public static func download(cli: String) async -> String? {
        do {
            if let said = try? await Shell.run(cli, ["--version"]), !hasSimulator(said.out.split(whereSeparator: \.isWhitespace).last ?? "") {
                let updated = try await Shell.run(cli, ["--no-metrics", "update"])
                guard updated.ok else { return Shell.lastLine(updated.err) }
            }
            let got = try await Shell.run("/usr/bin/env", [switchedOn, cli, "--no-metrics", "apksim", "--", "version"])
            return got.ok ? nil : Shell.lastLine(got.err)
        } catch {
            return error.localizedDescription
        }
    }

    private static let switchedOn = "ANDROID_CLI_APKSIM=1"

    // MARK: The sandbox

    /// The app may use the network, its screen in MobileRig and its own data. It can't read the rest of the home folder or other disks,
    /// nor change anything outside its data and macOS's folder for temporary files. It can't start or signal other programs, or reach
    /// their settings, the clipboard, the keychain, adb, the SSH agent or any other program's socket.
    static let rules = """
        (version 1)
        (allow default)
        (deny file-read-data (subpath (param "HOME")) (subpath "/Volumes"))
        (allow file-read-data
          (subpath (string-append (param "HOME") "/.android/cli")) (subpath (string-append (param "HOME") "/.android/bin"))
          (literal (param "CLI")) (literal (param "APK")) (subpath (param "OURS")))
        (deny file-write*)
        (allow file-write* (literal "/dev/null") (literal "/dev/zero") (literal "/dev/dtracehelper") (subpath "/private/var/folders") (regex #"^/private/tmp/droidsim-")
          (literal (string-append (param "HOME") "/.android/cli/bundles/lock"))
          (literal (string-append (param "HOME") "/.android/cli/packs/lock")))
        (allow file-read-data file-write*
          (subpath (string-append (param "HOME") "/.apksim/cache"))
          (subpath (string-append (param "HOME") "/.apksim/run/" (param "INSTANCE"))))
        (deny file-read-data (regex #"^/dev/(tty|pty|cu[.]|ptmx|console)"))
        (deny process-info*)
        (allow process-info* (target same-sandbox))
        (deny sysctl-read (sysctl-name-prefix "kern.procargs"))
        (deny ipc-posix-shm* ipc-sysv*)
        (allow ipc-posix-shm-read* (ipc-posix-name-prefix "apple."))
        (allow ipc-posix-shm* (ipc-posix-name (param "MEMORY")))
        (deny process-exec*)
        (allow process-exec* (literal "/usr/bin/arch") (literal (param "CLI"))
          (subpath (string-append (param "HOME") "/.android/cli")) (subpath (string-append (param "HOME") "/.android/bin")))
        (deny signal)
        (allow signal (target same-sandbox))
        (deny user-preference-read user-preference-write)
        (deny mach-lookup (global-name "com.apple.SecurityServer") (global-name "com.apple.securityd.xpc")
          (global-name "com.apple.pasteboard.1") (global-name "com.apple.sysmond"))
        (deny appleevent-send) (deny lsopen) (deny job-creation)
        (deny network-outbound (remote unix-socket) (remote tcp "localhost:\(Endpoints.Port.adb)"))
        (allow network-outbound (literal "/private/var/run/mDNSResponder") (literal (param "SCREEN"))
          (subpath (string-append (param "HOME") "/.apksim/run/" (param "INSTANCE"))))
        """

    /// Its data's folder. By file, so that no two apps share one and a new build of the same file keeps its data.
    public static func instance(of file: String) -> String {
        "mobilerig-" + SHA256.hash(data: Data(file.utf8)).prefix(8).map { String(format: "%02x", $0) }.joined()
    }

    /// The sandbox compares real paths, so each must be one.
    static func confined(_ command: [String], home: String, cli: String, apk: String, instance: String, ours: String = "/none", screen: String = "/none", memory: String = "/none", rules: String = rules) -> [String] {
        ["/usr/bin/sandbox-exec", "-D", "HOME=\(home)", "-D", "CLI=\(cli)", "-D", "APK=\(apk)", "-D", "INSTANCE=\(instance)", "-D", "OURS=\(ours)", "-D", "SCREEN=\(screen)", "-D", "MEMORY=\(memory)", "-p", rules] + command
    }

    static func realPath(_ path: String) -> String? {
        guard let real = realpath(path, nil) else { return nil }
        defer { free(real) }
        return String(cString: real)
    }

    // MARK: Running

    /// Runs the app until it ends. Cancelling ends it. `ours` holds the library it draws through and the phone's profile.
    @concurrent public static func run(
        _ apk: URL, cli: String, ours: URL, on screen: DroidPictures, erasing: Bool, heard: @escaping @Sendable ([Event], [LogLine]) -> Void
    ) async -> Ending {
        defer { screen.end() }
        guard let ours = realPath(ours.path) else { return .failed("This copy of the app has no screen for droidsim. Build it with make app.") }
        guard let file = realPath(apk.path) else { return .failed("The file is no longer there.") }
        guard let cli = realPath(cli), let home = realPath(URL.homeDirectory.path) else { return .failed("The Android CLI is no longer there.") }
        let instance = instance(of: file)
        // Google's launcher makes these, but may not from inside the sandbox.
        for folder in ["cache", "run/\(instance)"] {
            try? FileManager.default.createDirectory(atPath: "\(home)/.apksim/\(folder)", withIntermediateDirectories: true)
        }
        var command = [cli, "--no-metrics", "apksim", "--", file, "--instance", instance, "--profile", "\(ours)/phone.json"]
        if erasing { command.append("--fresh") }
        let heardSoFar = Mutex<(rest: String, hasBegun: Bool, problem: String?)>(("", false, nil))
        // Both outputs as one, so that halves of lines don't mix.
        let arguments = ["-c", "exec \"$@\" 2>&1", "sh", "/usr/bin/env", switchedOn, "DROIDSIM_SDL2_LIB=\(ours)/libDroidScreen.dylib"] + screen.environment
            + confined(command, home: home, cli: cli, apk: file, instance: instance, ours: ours, screen: screen.socket, memory: screen.name)
        let ended = try? await Shell.run("/bin/sh", arguments, keep: 0) { piece in
            let (events, lines) = heardSoFar.withLock { so -> ([Event], [LogLine]) in
                var parts = (so.rest + piece).unicodeScalars.split(separator: "\n", omittingEmptySubsequences: false)
                so.rest = String(String.UnicodeScalarView(parts.removeLast().prefix(8192)))
                let whole = parts.map { Substring($0) }
                let events = whole.compactMap(event)
                if events.contains(where: { if case .began = $0 { true } else { false } }) { so.hasBegun = true }
                if let problem = whole.compactMap(problem).last { so.problem = problem }
                return (events, whole.compactMap { log($0) })
            }
            if !events.isEmpty || !lines.isEmpty { heard(events, lines) }
        }
        let (_, hasBegun, problem) = heardSoFar.withLock { $0 }
        return ending(ended?.code ?? 2, hasBegun: hasBegun, problem: problem)
    }

    /// Asks the app to close as if its window was, so that it can save.
    @concurrent public static func quit(_ apk: URL, cli: String) async {
        guard let file = realPath(apk.path) else { return }
        _ = try? await Shell.run("/usr/bin/env", [switchedOn, cli, "--no-metrics", "apksim", "--", "ctl", instance(of: file), "quit"])
    }

    @concurrent public static func memory(of pid: pid_t) async -> Int { Listeners.memory(of: pid) }

    // MARK: What it prints

    static func event(_ line: Substring) -> Event? {
        guard line.hasPrefix("DROIDSIM-RUN ") else { return line.contains(" DROIDSIM-GPU first frame ") ? .shown : nil }
        if let m = line.firstMatch(of: /^DROIDSIM-RUN window .* title=(.+)$/) { return .title(String(m.1.prefix(80))) }
        if let m = line.firstMatch(of: /^DROIDSIM-RUN bound .* pid=(\d+)/), let pid = pid_t(m.1) { return .began(pid) }
        return line.hasPrefix("DROIDSIM-RUN idle ") ? .shown : nil
    }

    /// Why it did not start, in its own words, without the path of the file.
    static func problem(_ line: Substring) -> String? {
        guard let m = line.wholeMatch(of: /(?:droidsim|[Ee]rror): (.+)/), ![": profile ", ": install skipped", "reset instance", ": Success"].contains(where: m.1.contains) else { return nil }
        let words = m.1.replacing(/\ \(.*\)$/, with: "").split(separator: ": ").filter { !$0.hasPrefix("/") }.joined(separator: ": ")
        return words.prefix(1).uppercased() + words.dropFirst().prefix(160) + (words.hasSuffix(".") ? "" : ".")
    }

    static func ending(_ code: Int32, hasBegun: Bool, problem: String?) -> Ending {
        switch code {
        case 0: .finished
        case 1 where hasBegun: .crashed
        case 3: .frozen
        case _ where hasBegun: .killed
        default: .failed(problem ?? "The app could not start.")
        }
    }

    /// Android's own log lines, and what `apksim` says between them.
    static func log(_ line: Substring, now: Date = .now) -> LogLine? {
        guard !line.isEmpty else { return nil }
        guard let m = line.wholeMatch(of: /(\d\d)-(\d\d) (\d\d):(\d\d):(\d\d)\.(\d{3})\s+(\d+)\s+\d+\s+([VDIWEF])\s+(.*?)\s*: (.*)/),
            let level = LogLine.Level(rawValue: String(m.8)), let pid = Int(m.7), let millis = Double(m.6),
            let date = Calendar.current.date(from: DateComponents(
                year: Calendar.current.component(.year, from: now), month: Int(m.1), day: Int(m.2), hour: Int(m.3), minute: Int(m.4), second: Int(m.5)))
        else {
            let isBad = line.hasPrefix("DROIDSIM-RUN crash") || line.hasPrefix("droidsim: ") && problem(line) != nil
            return LogLine(t: now.timeIntervalSince1970 * 1000, level: isBad ? .error : .info, tag: "apksim", pid: 0, msg: String(line.prefix(4096)))
        }
        return LogLine(t: date.timeIntervalSince1970 * 1000 + millis, level: level, tag: String(m.9.prefix(128)), pid: pid, msg: String(m.10.prefix(4096)))
    }
}
