// The SDK's adb, for emulators and phones on USB: app actions, links, installs and the log.
import Darwin
import Foundation
import MobileRigShared

// `adb shell` joins its arguments into one device shell command line, so every value is checked against
// a strict pattern here (again: the wire checks first) and then single-quoted.
enum Adb {
    private static func isPackage(_ text: String) -> Bool {
        matches(text, #/[a-zA-Z][a-zA-Z0-9_]*(\.[a-zA-Z][a-zA-Z0-9_]*)+/#)
    }

    private static func quote(_ text: String) -> String { "'\(text.replacingOccurrences(of: "'", with: "'\\''"))'" }

    /// The arguments for one action, or nil when a value fails its pattern.
    static func appArguments(_ action: AppAction, _ package: String) -> [String]? {
        guard isPackage(package) else { return nil }
        return switch action {
        case .launch: ["shell", "monkey -p \(quote(package)) -c android.intent.category.LAUNCHER 1"]
        case .stop: ["shell", "am force-stop \(quote(package))"]
        case .clear: ["shell", "pm clear \(quote(package))"]
        case .uninstall: ["uninstall", package]
        }
    }

    /// Opens the app's launcher activity with `am start`'s own arguments, such as `--es name value`.
    static func launchArguments(_ component: String, _ words: [String]) -> [String]? {
        guard matches(component, #/[a-zA-Z0-9_.]+\/[a-zA-Z0-9_.$]+/#), words.allSatisfy(isLaunchWord) else { return nil }
        return ["shell", (["am start -S -n \(quote(component))"] + words.map(quote)).joined(separator: " ")]
    }

    static func launch(_ adb: String, _ serial: String, _ package: String, _ words: [String], word: String) -> ActionResult {
        guard !words.isEmpty else { return app(adb, serial, .launch, package, word: word) }
        guard isPackage(package) else { return .fail("That package name is not allowed.") }
        let found = run(
            adb, serial,
            ["shell", "cmd package resolve-activity --brief --query-flags 0 -a android.intent.action.MAIN -c android.intent.category.LAUNCHER -p \(quote(package))"])
        guard found.ok, let arguments = launchArguments(found.text.trimmingCharacters(in: .whitespaces), words) else {
            return .fail("\(package) has no screen to open on this \(word).")
        }
        let r = run(adb, serial, arguments)
        return r.ok ? .done("Launched \(package).") : r
    }

    /// Back, Home and Recents go through adb: the emulator's gRPC sends them as keyboard keys, which an
    /// AVD with hw.keyboard=no silently drops. Nil for any other key.
    static func navigationArguments(_ key: String) -> [String]? {
        let codes = ["GoBack": "KEYCODE_BACK", "GoHome": "KEYCODE_HOME", "AppSwitch": "KEYCODE_APP_SWITCH"]
        return codes[key].map { ["shell", "input keyevent \($0)"] }
    }

    static func urlArguments(_ url: String) -> [String]? {
        guard Name.isURL(url) else { return nil }
        return ["shell", "am start -a android.intent.action.VIEW -d \(quote(url))"]
    }

    /// Runs adb for one device and reports success in a line the user can read.
    static func run(_ adb: String, _ serial: String, _ arguments: [String], timeout: TimeInterval = 180) -> ActionResult {
        let r = Child.run([adb, "-s", serial] + arguments, timeout: timeout)
        let text = "\(r.text)\n\(r.errorText)".trimmingCharacters(in: .whitespacesAndNewlines)
        // am, pm and monkey often exit 0 on failure; their output says what happened.
        let failed = !r.ok || text.contains(#/(?i)Error|Exception|No activities found|Unknown package|Failure|not found/#)
        return ActionResult(ok: !failed, text: (text.split(separator: "\n").last.map(String.init) ?? "").cut(to: 300))
    }

    /// App actions the same way for an emulator and a phone on USB; `word` is what to call it.
    static func app(_ adb: String, _ serial: String, _ action: AppAction, _ package: String, word: String) -> ActionResult {
        guard let arguments = appArguments(action, package) else { return .fail("That package name is not allowed.") }
        let r = run(adb, serial, arguments)
        let verb = [AppAction.launch: "Launched", .stop: "Stopped", .clear: "Cleared data for", .uninstall: "Uninstalled"]
        if r.ok { return .done("\(verb[action]!) \(package).") }
        // monkey and pm print internals when the app is missing; say it plainly instead.
        let missing = r.text.contains(#/(?i)No activities found|Unknown package|not installed|DELETE_FAILED_INTERNAL|LAUNCHER/#)
        return missing ? .fail("\(package) is not installed on this \(word).") : r
    }

    static func open(_ adb: String, _ serial: String, url: String) -> ActionResult {
        guard let arguments = urlArguments(url) else { return .fail("That URL is not allowed.") }
        let r = run(adb, serial, arguments)
        return r.ok ? .done("Opened \(url)") : r
    }

    /// adb names the file it failed on; that path is the rig's, so only the reason goes out.
    static func installFailure(_ r: ActionResult, path: String) -> ActionResult {
        let code = r.text.firstMatch(of: #/Failure \[[A-Z0-9_]+[^\]]*\]/#).map { String($0.0) }
        return .fail("Install failed: \(code ?? r.text.replacingOccurrences(of: path, with: "the build"))")
    }
}

func parseLogcat(_ raw: String) -> LogLine? {
    guard let line = LogcatLine.read(raw[...]), let level = LogLine.Level(rawValue: line.level) else { return nil }
    return LogLine(t: line.t, level: level, tag: line.tag, pid: line.pid, msg: line.msg)
}

/// The device's log, its last lines first, until what is returned is called.
func logcat(_ adb: String, _ serial: String, line: @escaping (LogLine) -> Void) -> (@Sendable () -> Void)? {
    guard let child = try? Child([adb, "-s", serial, "logcat", "-v", "epoch", "-T", String(logHistory)], output: .pipe) else { return nil }
    var lines = Lines()
    child.stream { piece in
        lines.push(piece) { if let parsed = parseLogcat($0) { line(parsed) } }
    }
    return { child.signal(SIGKILL) }
}
