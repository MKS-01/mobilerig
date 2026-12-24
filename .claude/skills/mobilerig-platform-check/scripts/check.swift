// What an Xcode or Android update can break, checked on this Mac; prints no identifiers or home paths.
// swift check.swift [--online] [--iphone] [--accept] [--json]. Exit 0 as before, 1 broken, 3 moved, 2 not run.
import Foundation

struct Result: Encodable {
    var name: String
    var status: String  // ok, moved, broken or skipped
    var detail: String
}

let flags = Set(CommandLine.arguments.dropFirst())
let here = URL(filePath: #filePath).deletingLastPathComponent()
let repo = here.appending(path: "../../../..").standardizedFileURL.path
let baselineFile = here.appending(path: "baseline.json").path
let coreDevice = "/Library/Developer/PrivateFrameworks/CoreDevice.framework/Versions/A"
let coreSimulator = "/Library/Developer/PrivateFrameworks/CoreSimulator.framework"
let devicectl = "\(coreDevice)/Resources/bin/devicectl"
let sdks = [NSHomeDirectory() + "/Library/Android/sdk", "/opt/homebrew/share/android-commandlinetools"]

var results: [Result] = []
func report(_ name: String, _ status: String, _ detail: String) { results.append(Result(name: name, status: status, detail: detail)) }
func check(_ name: String, _ missing: [String], _ fine: String) {
    report(name, missing.isEmpty ? "ok" : "broken", missing.isEmpty ? fine : "missing: \(missing.joined(separator: ", "))")
}

/// Output goes to a file, so a chatty tool can't fill a pipe and stall.
func run(_ command: [String], timeout: TimeInterval = 60) -> (ok: Bool, out: String) {
    let file = FileManager.default.temporaryDirectory.appending(path: "check-\(UUID().uuidString)")
    FileManager.default.createFile(atPath: file.path, contents: nil)
    defer { try? FileManager.default.removeItem(at: file) }
    let process = Process()
    process.executableURL = URL(filePath: "/usr/bin/env")
    process.arguments = command
    process.standardInput = FileHandle.nullDevice
    guard let out = try? FileHandle(forWritingTo: file) else { return (false, "") }
    process.standardOutput = out
    process.standardError = out
    guard (try? process.run()) != nil else { return (false, "") }
    let limit = DispatchWorkItem { process.terminate() }
    DispatchQueue.global().asyncAfter(deadline: .now() + timeout, execute: limit)
    process.waitUntilExit()
    limit.cancel()
    return (process.terminationStatus == 0, String(decoding: (try? Data(contentsOf: file)) ?? Data(), as: UTF8.self))
}

func read(_ path: String) -> String { (try? String(contentsOfFile: path, encoding: .utf8)) ?? "" }
func first(_ text: String, _ pattern: String, _ group: Int = 1) -> String? {
    guard let regex = try? NSRegularExpression(pattern: pattern, options: [.anchorsMatchLines]),
        let match = regex.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)),
        let range = Range(match.range(at: group), in: text)
    else { return nil }
    return String(text[range])
}
func bundleVersion(_ plist: String) -> String? {
    let r = run(["defaults", "read", plist, "CFBundleVersion"])
    return r.ok ? r.out.trimmingCharacters(in: .whitespacesAndNewlines) : nil
}

func versions() {
    let xcode = run(["xcodebuild", "-version"]).out
    let emulator = sdks.map { read("\($0)/emulator/source.properties") }.first { !$0.isEmpty } ?? ""
    let macOS = run(["sw_vers", "-productVersion"]).out.trimmingCharacters(in: .whitespacesAndNewlines)
    let now: [(String, String?)] = [
        ("macOS", macOS.isEmpty ? nil : macOS),
        ("Xcode", first(xcode, #"Xcode (\S+)"#).map { "\($0) (\(first(xcode, #"Build version (\S+)"#) ?? "?"))" }),
        ("CoreDevice", bundleVersion("\(coreDevice)/Resources/Info.plist")),
        ("CoreSimulator", bundleVersion("\(coreSimulator)/Versions/A/Resources/Info.plist")),
        ("adb", first(run(["adb", "version"]).out, #"^Version (\S+)"#)),
        ("Android emulator", first(emulator, #"Pkg\.Revision=(\S+)"#)),
    ]
    var before = (try? JSONDecoder().decode([String: String].self, from: Data(read(baselineFile).utf8))) ?? [:]
    for (name, version) in now {
        guard let version else {
            report(name, "skipped", "not on this Mac")
            continue
        }
        if before[name] == version { report(name, "ok", version) } else { report(name, "moved", "\(before[name] ?? "not recorded") -> \(version)") }
        before[name] = version
    }
    if flags.contains("--accept") {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        try? ((try? encoder.encode(before)) ?? Data()).write(to: URL(filePath: baselineFile))
    }
}

func simulators() {
    let developer = run(["xcode-select", "-p"]).out.trimmingCharacters(in: .whitespacesAndNewlines)
    let kit = "\(developer)/../SharedFrameworks/SimulatorKit.framework/SimulatorKit"
    guard FileManager.default.fileExists(atPath: URL(filePath: kit).standardizedFileURL.path) else {
        return report("simulator frameworks", "skipped", "no Xcode selected")
    }
    let exported = run(["dyld_info", "-exports", kit]).out + run(["dyld_info", "-exports", "\(coreSimulator)/CoreSimulator"]).out
    let wanted = [
        "_IndigoHIDMessageForMouseNSEvent", "_IndigoHIDMessageForButton", "_IndigoHIDMessageForKeyboardArbitrary",
        "SimDeviceLegacyHIDClient", "_OBJC_CLASS_$_SimServiceContext",
    ]
    check("simulator frameworks", wanted.filter { !exported.contains($0) }, "SimBridge's symbols are there")
}

func devices() -> [[String: Any]] {
    let out = run([devicectl, "list", "devices", "--quiet", "--timeout", "20", "--json-output", "-"]).out
    guard let from = out.firstIndex(of: "{"), let to = out.lastIndex(of: "}"),
        let json = (try? JSONSerialization.jsonObject(with: Data(out[from...to].utf8))) as? [String: Any]
    else { return [] }
    return (json["result"] as? [String: Any])?["devices"] as? [[String: Any]] ?? []
}

func isPhysical(_ device: [String: Any]) -> Bool { (device["hardwareProperties"] as? [String: Any])?["reality"] as? String == "physical" }

func apple() {
    guard FileManager.default.fileExists(atPath: devicectl) else { return report("devicectl", "skipped", "no Xcode") }
    let all = devices()
    // What IPhone.swift and the helper's Devicectl.swift read; names only, never values.
    var fields = [
        "identifier", "connectionProperties.pairingState", "connectionProperties.tunnelState",
        "deviceProperties.osVersionNumber", "hardwareProperties.reality", "hardwareProperties.platform",
        "hardwareProperties.marketingName",
    ]
    let real = all.contains(where: isPhysical)
    if real { fields.append("deviceProperties.developerModeStatus") }
    // A phone that is away has no tunnel, so no address to read.
    if all.contains(where: { isPhysical($0) && ($0["connectionProperties"] as? [String: Any])?["tunnelState"] as? String == "connected" }) {
        fields.append("connectionProperties.tunnelIPAddress")
    }
    let missing = fields.filter { path in
        let parts = path.split(separator: ".").map(String.init)
        return !all.contains { device in
            parts.count == 1 ? device[parts[0]] != nil : (device[parts[0]] as? [String: Any])?[parts[1]] != nil
        }
    }
    if all.isEmpty {
        report("devicectl list", "skipped", "nothing listed to read the fields from")
    } else {
        check("devicectl list", missing, real ? "fields read" : "fields read (no real iPhone)")
    }

    let commands = [["device", "install", "app"], ["device", "process", "launch"], ["device", "info", "displays"]]
    check("devicectl commands", commands.filter { !run([devicectl, "help"] + $0).ok }.map { $0.joined(separator: " ") },
        "install, launch and displays are there")

    let hub = run(["mdfind", "kMDItemCFBundleIdentifier == 'com.apple.dt.Devices'"]).out
    report("Device Hub", hub.contains("/") ? "ok" : "broken", hub.contains("/") ? "installed" : "not found by its bundle id")

    let chrome = "/Library/Developer/DeviceKit/Chrome"
    let bodies = ((try? FileManager.default.contentsOfDirectory(atPath: chrome)) ?? []).contains {
        FileManager.default.fileExists(atPath: "\(chrome)/\($0)/Contents/Resources/chrome.json")
    }
    report("Apple device bodies", bodies ? "ok" : "broken", bodies ? "chrome.json found" : "DeviceArt finds no chrome.json")
}

func android() {
    if let sdk = sdks.first(where: { FileManager.default.fileExists(atPath: "\($0)/emulator/lib/emulator_controller.proto") }) {
        let proto = read("\(sdk)/emulator/lib/emulator_controller.proto")
        let calls = ["streamScreenshot", "getStatus", "sendTouch", "sendKey", "setPhysicalModel", "setPosture"]
        check("emulator gRPC", calls.filter { first(proto, "\\brpc (\($0))\\b") == nil }, "the calls mobilerigd makes are there")
        let help = run(["\(sdk)/emulator/emulator", "-help"]).out
        check("emulator flags", ["-grpc-use-token", "-no-window", "-grpc <port>", "-gpu"].filter { !help.contains($0) }, "as mobilerigd starts it")
    } else {
        report("emulator", "skipped", "no SDK with an emulator")
    }

    let adb = run(["adb", "help"]).out
    if adb.isEmpty {
        report("adb commands", "skipped", "no adb")
    } else {
        check("adb commands", ["pair", "mdns"].filter { first(adb, "^\\s*(\($0))\\b") == nil }, "pair and mdns are there")
    }

    // Hidden calls the phone program makes, in the newest Android sources this SDK has. The phone has the last word.
    let sources = sdks.flatMap { sdk in
        ((try? FileManager.default.contentsOfDirectory(atPath: "\(sdk)/sources")) ?? []).map { "\(sdk)/sources/\($0)" }
    }.max { $0.compare($1, options: .numeric) == .orderedAscending }
    if let sources {
        let wanted = [
            ("display/DisplayManager", #"(createVirtualDisplay\(@NonNull String name, int width, int height,\s*int displayIdToMirror)"#),
            ("display/DisplayManagerGlobal", #"(DisplayInfo getDisplayInfo\(int)"#),
            ("input/InputManagerGlobal", #"(boolean injectInputEvent\(InputEvent \w+, int \w+\))"#),
        ]
        let gone = wanted.filter { first(read("\(sources)/android/hardware/\($0.0).java"), $0.1) == nil }.map { $0.0 }
        check("Android hidden calls", gone, "in \(sources.split(separator: "/").last!), as the phone program makes them")
    } else {
        report("Android hidden calls", "skipped", "no Android sources in the SDK")
    }
}

func fetch(_ url: String, method: String = "GET") async -> (ok: Bool, data: Data)? {
    var request = URLRequest(url: URL(string: url)!, timeoutInterval: 20)
    request.httpMethod = method
    request.setValue("platform-check", forHTTPHeaderField: "User-Agent")
    guard let (data, response) = try? await URLSession.shared.data(for: request) else { return nil }
    return ((response as? HTTPURLResponse).map { (200..<300).contains($0.statusCode) } ?? false, data)
}

func online() async {
    let terms = read("\(repo)/apps/mac/Sources/MobileRigSetup/AndroidTerms.swift")
    var gone: [String] = []
    for part in terms.split(separator: "\"") where part.hasPrefix("https:") && part.hasSuffix(".xml") {
        if await fetch(String(part), method: "HEAD")?.ok != true { gone.append(String(part.split(separator: "/").last!)) }
    }
    check("Android licence files", gone, "Google still serves them")
}

/// Asks the paired iPhone for its screen for 15 seconds, counts the pictures and keeps none. No input.
func iphone() {
    let name = "iPhone screen"
    let helper = [
        "apps/mac/dist/MobileRig.app/Contents/MacOS/mobilerig-iphone", "native/mobilerig-iphone/.build/release/mobilerig-iphone",
    ].map { "\(repo)/\($0)" }.first { FileManager.default.fileExists(atPath: $0) }
    guard let helper else { return report(name, "skipped", "no mobilerig-iphone: run make app (needs Xcode 27)") }
    guard let identifier = devices().first(where: isPhysical)?["identifier"] as? String else {
        return report(name, "skipped", "no iPhone paired")
    }
    if run(["pgrep", "-x", "mobilerig-iphone"]).ok { return report(name, "skipped", "the app has it open: close its window") }

    let process = Process()
    process.executableURL = URL(filePath: helper)
    process.arguments = [identifier]
    let input = Pipe(), output = Pipe(), errors = Pipe()
    (process.standardInput, process.standardOutput, process.standardError) = (input, output, errors)
    guard (try? process.run()) != nil else { return report(name, "broken", "mobilerig-iphone did not start") }
    DispatchQueue.global().asyncAfter(deadline: .now() + 15) { try? input.fileHandleForWriting.close() }
    DispatchQueue.global().asyncAfter(deadline: .now() + 35) { process.terminate() }
    var said = Data()
    let heard = DispatchGroup()
    DispatchQueue.global().async(group: heard) { said = (try? errors.fileHandleForReading.readToEnd()) ?? Data() }
    let bytes = [UInt8]((try? output.fileHandleForReading.readToEnd()) ?? Data())
    heard.wait()
    // Our framing (docs/PROTOCOL.md): "MRV1", then a kind, a length and that many bytes. 3 and 4 are pictures.
    func word(_ at: Int) -> Int { (0..<4).reduce(0) { $0 << 8 | Int(bytes[at + $1]) } }
    var pictures = 0, at = 4
    while at + 5 <= bytes.count {
        if bytes[at] >= 3 { pictures += 1 }
        at += 5 + word(at + 1)
    }
    let sentence = String(decoding: said, as: UTF8.self).split(separator: "\n").last { $0.hasSuffix(".") }
        .map { $0.replacingOccurrences(of: "mobilerig-iphone: ", with: "") }
    report(name, pictures > 0 ? "ok" : "broken", pictures > 0 ? "\(pictures) pictures in 15 s" : sentence ?? "no picture, and it said nothing")
}

versions()
simulators()
apple()
android()
if flags.contains("--online") { await online() }
if flags.contains("--iphone") { iphone() }

if flags.contains("--json") {
    let encoder = JSONEncoder()
    encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
    print(String(decoding: (try? encoder.encode(results)) ?? Data(), as: UTF8.self))
} else {
    for r in results { print("\(r.status.padding(toLength: 8, withPad: " ", startingAt: 0))\(r.name): \(r.detail)") }
}
exit(results.contains { $0.status == "broken" } ? 1 : results.contains { $0.status == "moved" } ? 3 : 0)
