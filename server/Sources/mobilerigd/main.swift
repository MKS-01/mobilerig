// mobilerigd, the rig's server, under launchd as _mobilerig: `mobilerigd --bind 10.0.0.1 [--port 7412]`.
// The app also runs it on the Mac you work on, for that Mac's own devices: `mobilerigd --local --home <folder> --port 0`.
// A build's git runs `mobilerigd git-read` in place of ssh, to read a private repo through the Mac that started it.
// Each simulator has a child of its own: `mobilerigd sim <udid> [--box 1600] [--developer-dir <Xcode>/Contents/Developer]`.
import Darwin
import Foundation
import MobileRigShared
import Server

/// The emulator renders 1080x2400; fitting it in a 1600 box keeps the shape (720x1600, or 1600x720
/// turned) at under half the pixels.
private let box = 1600

private func fail(_ words: String, _ code: Int32 = 2) -> Never {
    FileHandle.standardError.write(Data("mobilerigd: \(words)\n".utf8))
    exit(code)
}

/// `--name value` pairs; a name that is not known is refused rather than ignored.
private func options(_ arguments: [String], _ known: Set<String>) -> [String: [String]] {
    var out: [String: [String]] = [:]
    var rest = arguments[...]
    while let argument = rest.popFirst() {
        guard argument.hasPrefix("--"), known.contains(String(argument.dropFirst(2))) else { fail("unknown option \(argument)") }
        let name = String(argument.dropFirst(2))
        if ["no-devices", "local"].contains(name) {
            out[name] = []
        } else {
            guard let value = rest.popFirst() else { fail("\(argument) needs a value") }
            out[name, default: []].append(value)
        }
    }
    return out
}

private let xcode = "/Applications/Xcode.app/Contents/Developer"
private var arguments = Array(CommandLine.arguments.dropFirst())

// git runs this in place of ssh, in a build.
if arguments.first == "git-read" { readThroughMac(Array(arguments.dropFirst())) }

if arguments.first == "sim" {
    guard arguments.count >= 2 else { fail("sim needs a simulator's UDID") }
    let given = options(Array(arguments.dropFirst(2)), ["box", "developer-dir"])
    mirrorSimulator(
        udid: arguments[1], developerDir: given["developer-dir"]?.last ?? xcode,
        box: given["box"]?.last.flatMap { Int($0) } ?? box)
}

// `mobilerigd devices list | catalog | add <model> <system> <name> | delete <id> <key>`, for the rig's own window.
private var deviceWords: [String]?
if arguments.first == "devices" {
    let end = arguments.firstIndex { $0.hasPrefix("--") } ?? arguments.endIndex
    deviceWords = Array(arguments[1..<end])
    arguments = Array(arguments[end...])
}

private let given = options(
    arguments,
    [
        "bind", "max-macs", "max-primaries", "port", "idle-minutes", "home", "rig", "no-devices", "sdk", "build-sdk",
        "java-home", "macmon", "developer-dir", "phone-jar", "local",
    ])
private func value(_ name: String, _ fallback: String) -> String { given[name]?.last ?? fallback }

private let userHome = ProcessInfo.processInfo.environment["HOME"] ?? FileManager.default.homeDirectoryForCurrentUser.path
/// This Mac's own devices, for the app that started it: loopback only, no builds, and it ends with the app.
private let isLocal = given["local"] != nil
private let binds = isLocal ? [Endpoints.Address.loopback] : given["bind"] ?? []
if isLocal, given["bind"] != nil || given["home"] == nil { fail("--local takes --home and no --bind") }
Place.isThisMac = isLocal
if binds.isEmpty, deviceWords == nil { fail("--bind <bridge address> is required (never a wildcard)") }
private let idle = value("idle-minutes", "30")
// "30m" must not quietly mean never.
if idle.wholeMatch(of: #/[0-9]{1,4}/#) == nil { fail("--idle-minutes takes whole minutes, or 0 for never") }
guard let port = Int(value("port", String(Endpoints.Port.server))), (0...65535).contains(port) else { fail("--port takes a port number") }

private let home = value("home", "\(userHome)/.mobilerig")
private let rig = value("rig", "rig-alpha")
private let sdk = value("sdk", "/opt/homebrew/share/android-commandlinetools")
private let buildSDK = value("build-sdk", "\(userHome)/android-sdk")

private let jdk = "/opt/homebrew/opt/openjdk@21/libexec/openjdk.jdk/Contents/Home"

private func androidDevices() -> AndroidDevices {
    AndroidDevices(home: userHome, sdk: sdk, box: box, notes: "\(home)/emulators.json", java: value("java-home", jdk),
        images: isLocal ? "\(home)/android-images" : nil)
}

// The rig's devices: AVDs, USB phones and, with Xcode, iOS simulators. None runs until a Mac boots one.
private func deviceManager(_ android: AndroidDevices = androidDevices()) -> CombinedDevices {
    CombinedDevices(
        android,
        [
            ("usb-", UsbDevices(sdk: sdk, jar: value("phone-jar", URL(filePath: ownPath()).deletingLastPathComponent().appending(path: "mobilerig-android.jar").path))),
            ("ios-", SimulatorDevices(developerDir: value("developer-dir", xcode), mirror: ownPath(), box: box, notes: "\(home)/simulators.json")),
        ])
}

if let words = deviceWords {
    // The window may close before a download ends, which goes on.
    signal(SIGPIPE, SIG_IGN)
    let say: @Sendable (Data) -> Void = { data in
        let line = [UInt8](data) + [10]
        var sent = 0
        while sent < line.count {
            let n = line[sent...].withUnsafeBytes { write(1, $0.baseAddress, $0.count) }
            if n <= 0 { return }
            sent += n
        }
    }
    let making = DeviceCommand.making(say: say)
    // The window's Cancel ends this process: what it started must not go on.
    signal(SIGTERM, SIG_IGN)
    let stop = DispatchSource.makeSignalSource(signal: SIGTERM, queue: DispatchQueue(label: "mobilerig.stop"))
    stop.setEventHandler { making.cancel() }
    stop.resume()
    let command = DeviceCommand(
        manager: deviceManager(), audit: AuditLog(path: "\(home)/audit.log"),
        isPaused: { FileManager.default.fileExists(atPath: "\(home)/paused") })
    let code = command.run(words, making, say: say)
    if code == 2 { fail("devices takes list, catalog, add <model> <system> <name> or delete <id> <key>") }
    exit(code)
}

private func read(_ path: String) -> String {
    guard let text = try? String(contentsOfFile: path, encoding: .utf8) else {
        fail("\((path as NSString).lastPathComponent) can't be read", 1)
    }
    return text
}

private let peerFiles = ((try? FileManager.default.contentsOfDirectory(atPath: "\(home)/peers")) ?? [])
    .filter { $0.hasSuffix(".crt") }.sorted()
private let trust: Trust
do {
    trust = try Trust(
        key: read("\(home)/identity.key"), certificate: read("\(home)/identity.crt"),
        peers: peerFiles.map { read("\(home)/peers/\($0)") })
} catch {
    fail(error.localizedDescription, 1)
}

// A write to a child or a socket that has gone must not end the server.
signal(SIGPIPE, SIG_IGN)

// build-app.sh puts the app's version and the server's last commit in the binary's Info.plist.
private let version = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "0.0.0-dev"

private let audit = AuditLog(path: "\(home)/audit.log")
// The app sends each project here over SSH, as this user.
private var buildOptions = BuildOptions(
    projects: "\(userHome)/projects", store: "\(home)/builds", home: userHome,
    env: [
        "HOME": userHome,
        "PATH": "/opt/homebrew/bin:/usr/bin:/bin:/usr/sbin:/sbin",
        "JAVA_HOME": value("java-home", jdk),
        "ANDROID_HOME": buildSDK,
        "ANDROID_SDK_ROOT": buildSDK,
        "LANG": "en_US.UTF-8",
        "TERM": "dumb",
        // Nobody is there to say yes to the Yarn or pnpm a project pins.
        "COREPACK_ENABLE_DOWNLOAD_PROMPT": "0",
    ],
    rig: rig, audit: audit)
buildOptions.appId = aapt2AppId(sdk: buildSDK)
if !isLocal { buildOptions.git = GitReads(path: "\(home)/git.sock", helper: "'\(ownPath())' git-read", audit: audit) }
// Only with Xcode there: git and others refuse to run when this names no folder.
if FileManager.default.fileExists(atPath: value("developer-dir", xcode)) { buildOptions.env["DEVELOPER_DIR"] = value("developer-dir", xcode) }
// Only as the build user: run by hand as yourself, this would end your own Gradle daemons.
if NSUserName() == "_mobilerig" {
    buildOptions.stopLeftovers = { endGradleDaemons() }
    buildOptions.tidy = { clearHalfInstalled(sdk: buildSDK) }
}
// Not made for --local: opening the queue tidies the projects folder, which there is your own.
private let builds = isLocal ? nil : BuildQueue(buildOptions)

private var daemonOptions = DaemonOptions(
    bind: binds, port: port, trust: trust, peerNames: peerFiles.map { String($0.dropLast(4)) }, rig: rig, version: version)
(daemonOptions.isLocal, daemonOptions.waitsForCable) = (isLocal, !isLocal)
if let most = Int(value("max-primaries", value("max-macs", String(defaultMaxMacs)))) { daemonOptions.maxMacs = most }
daemonOptions.audit = audit
// A build is a shell on the Mac it runs on: only a rig, which has a user for it, builds.
daemonOptions.builds = builds
// Read each time, so a change in the rig's window needs no restart.
daemonOptions.idleMinutes = {
    let chosen = (try? String(contentsOfFile: "\(home)/idle-minutes", encoding: .utf8))?
        .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
    return Int(chosen.wholeMatch(of: #/[0-9]{1,4}/#) != nil ? chosen : idle) ?? 0
}
// The rig's window writes it, and Resume removes it.
daemonOptions.paused = { FileManager.default.fileExists(atPath: "\(home)/paused") }
// The rig's window writes this one too. Nothing else turns wireless on.
daemonOptions.wireless = { FileManager.default.fileExists(atPath: "\(home)/wireless") }
daemonOptions.wirelessAddress = { wirelessAddress() }
daemonOptions.wirelessName = { wirelessName() }
daemonOptions.stateFile = "\(home)/state.json"
daemonOptions.namesFile = "\(home)/names.json"
daemonOptions.computer = computerName()

if given["no-devices"] == nil {
    let android = androidDevices()
    DispatchQueue.global().async { android.tidy() }
    let manager = deviceManager(android)
    daemonOptions.devices = .init(manager: manager, uploads: "\(home)/uploads")
    daemonOptions.sampler = MacmonSampler(value("macmon", MacmonSampler.path))
    daemonOptions.source = "emulator"
}

private let daemon: Daemon
do {
    daemon = try Daemon(daemonOptions)
} catch {
    fail(error.localizedDescription, 1)
}

// An update stops mobilerigd with SIGTERM: take the running build with it.
private let stops = [SIGTERM, SIGINT].map { number in
    signal(number, SIG_IGN)
    let source = DispatchSource.makeSignalSource(signal: number, queue: DispatchQueue(label: "mobilerig.stop"))
    source.setEventHandler {
        builds?.stop()
        exit(0)
    }
    source.resume()
    return source
}

// The app holds the other end of stdin: it closes when the app quits or crashes.
if isLocal {
    Thread.detachNewThread {
        var byte: UInt8 = 0
        while true {
            let n = Darwin.read(0, &byte, 1)
            guard n == 0 || (n < 0 && errno != EINTR) else { continue }
            // Downloads and what runs on a phone would outlive it; emulators and simulators are meant to.
            daemon.stop()
            // Longer than `Child.stop` gives a tool before it kills it.
            Thread.sleep(forTimeInterval: 2.5)
            exit(0)
        }
    }
}

// On a rig stdout and stderr are launchd's log file; run by hand or by the app, neither is a file.
private let logCap = DispatchSource.makeTimerSource(queue: DispatchQueue(label: "mobilerig.log"))
logCap.schedule(deadline: .now(), repeating: 60)
logCap.setEventHandler { for fd in [STDOUT_FILENO, STDERR_FILENO] { trimLog(fd) } }
logCap.resume()

// Callsign and counts only: no usernames, hostnames or paths in logs.
print("mobilerigd \(rig): \(daemon.ports.count) listener(s), port \(daemon.ports.first ?? port), \(peerFiles.count) pinned peer(s)")
fflush(stdout)
dispatchMain()
