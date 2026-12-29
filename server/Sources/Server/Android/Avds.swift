// Android virtual devices as files: each one's config, making one with Google's avdmanager, and what the running ones
// say about themselves.
import Darwin
import Foundation
import MobileRigShared

/// The emulator's posture numbers (Posture.PostureValue in emulator_controller.proto).
func postureValue(_ posture: Posture) -> Int {
    switch posture {
    case .closed: 1
    case .half: 2
    case .open: 3
    }
}

/// One Android virtual device on disk, before anything about it is running.
struct Avd {
    var avd: String
    var name: String
    var api: Int?
    var abi: String?
    /// Only on a foldable: the postures its hinge sensor defines.
    var postures: [Posture]?
    var isTablet = false
}

/// By the model's id in Google's list, as "pixel_tablet".
private func isTablet(_ model: String) -> Bool { model.contains("tablet") || model == "pixel_c" }

private func ini(_ text: String) -> [String: String] {
    var out: [String: String] = [:]
    for line in text.split(separator: "\n") {
        guard let equals = line.firstIndex(of: "=") else { continue }
        out[line[..<equals].trimmingCharacters(in: .whitespaces)] =
            line[line.index(after: equals)...].trimmingCharacters(in: .whitespaces)
    }
    return out
}

/// One AVD's config.ini: its display name, API level and ABI.
func parseAvdConfig(_ avd: String, _ text: String) -> Avd {
    let values = ini(text)
    let api = values["image.sysdir.1"]?.firstMatch(of: #/android-(\d+)/#).flatMap { Int($0.1) }
    // A device id like pixel_9_pro_fold reads better as "Pixel 9 Pro Fold".
    let fromID = (values["hw.device.name"] ?? "").split(separator: "_")
        .map { $0.prefix(1).uppercased() + $0.dropFirst() }.joined(separator: " ")
    let display = [values["avd.ini.displayname"], fromID, avd].compactMap { $0 }.first { !$0.isEmpty } ?? avd
    let postures =
        values["hw.sensor.hinge"] == "yes"
        ? (values["hw.sensor.posture_list"] ?? "").split(separator: ",").compactMap { part -> Posture? in
            let number = Int(part.trimmingCharacters(in: .whitespaces))
            return [Posture.closed, .half, .open].first { postureValue($0) == number }
        } : []
    return Avd(
        avd: avd, name: display.replacingOccurrences(of: "_", with: " ").cut(to: 64), api: api,
        abi: values["abi.type"].flatMap { $0.isEmpty ? nil : $0.cut(to: 32) }, postures: postures.isEmpty ? nil : postures,
        isTablet: isTablet(values["hw.device.name"] ?? ""))
}

/// hw.ramSize from config.ini ("2048", "2048M" or "2G"), in bytes.
func parseRamSize(_ text: String) -> Int? {
    guard let m = text.firstMatch(of: #/(?im)^hw\.ramSize[ \t]*=[ \t]*(\d+)[ \t]*([MG]?)B?[ \t]*\r?$/#), let n = Int(m.1)
    else { return nil }
    return n * 1024 * 1024 * (m.2.uppercased() == "G" ? 1024 : 1)
}

/// The emulator raises an AVD's memory to this whatever its config says, by its screen and not by its Android version
/// (measured on 37.3.10: 2.5 GB up to 1080x2424, 4 GB from 1280x2856).
private func leastRAM(isLarge: Bool) -> Int { (isLarge ? 4096 : 2560) * 1024 * 1024 }

/// The memory an emulator with this config.ini really gets.
func emulatorRAM(_ text: String) -> Int? {
    let values = ini(text)
    guard let configured = parseRamSize(text) else { return nil }
    guard let width = values["hw.lcd.width"].flatMap({ Int($0) }), let height = values["hw.lcd.height"].flatMap({ Int($0) }),
        (1...10_000).contains(width), (1...10_000).contains(height)
    else { return configured }
    return max(configured, leastRAM(isLarge: width * height > 3_000_000))
}

/// config.ini with the keyboard on, or nil when there is nothing to change. avdmanager leaves it off,
/// and the emulator then drops every key sent to it.
func withKeyboard(_ text: String) -> String? {
    guard !text.isEmpty, ini(text)["hw.keyboard"] != "yes" else { return nil }
    let others = text.split(separator: "\n").filter {
        $0.split(separator: "=").first?.trimmingCharacters(in: .whitespaces) != "hw.keyboard"
    }
    return (others.map(String.init) + ["hw.keyboard=yes"]).joined(separator: "\n") + "\n"
}

func isAvdName(_ text: String) -> Bool { Name.isDevice(text) }

func avdConfigPath(_ home: String, _ avd: String) -> String { "\(home)/.android/avd/\(avd).avd/config.ini" }

func avdConfig(_ home: String, _ avd: String) -> String {
    (try? String(contentsOfFile: avdConfigPath(home, avd), encoding: .utf8)) ?? ""
}

/// The AVDs in <home>/.android/avd, by folder: <name>.avd/config.ini.
func listAvds(_ home: String) -> [Avd] {
    let folders = (try? FileManager.default.contentsOfDirectory(atPath: "\(home)/.android/avd")) ?? []
    return folders.filter { $0.hasSuffix(".avd") }.map { String($0.dropLast(4)) }.filter(isAvdName)
        .map { parseAvdConfig($0, avdConfig(home, $0)) }
        .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
}

/// Console port n gives serial emulator-n and adb port n+1; the emulator wants it even.
struct EmulatorPorts: Equatable {
    var console: Int
    var grpc: Int
}

/// Headless, drawn by the Mac's GPU: in software a touch takes twice as long to show. gRPC needs the
/// per-boot token, and every port stays on loopback.
func emulatorArguments(_ avd: String, _ ports: EmulatorPorts) -> [String]? {
    guard isAvdName(avd), ports.console % 2 == 0, Endpoints.Port.emulators.contains(ports.console) else { return nil }
    return [
        "-avd", avd, "-no-window", "-no-audio", "-no-boot-anim", "-gpu", "host",
        "-port", String(ports.console), "-grpc", String(ports.grpc), "-grpc-use-token",
    ]
}

/// The first free console port pair, given the ones in use.
func freePorts(_ used: [Int]) -> EmulatorPorts? {
    stride(from: Endpoints.Port.emulators.lowerBound, to: Endpoints.Port.emulators.upperBound, by: 2).first { !used.contains($0) }
        .map { EmulatorPorts(console: $0, grpc: Endpoints.Port.emulatorGRPC.lowerBound + ($0 - Endpoints.Port.emulators.lowerBound)) }
}

// MARK: Making one

/// Google's own tool for AVDs. It is a Java program, and asks a question that "no" answers.
func avdmanager(_ arguments: [String], home: String, sdk: String, java: String) -> Output {
    var env = ProcessInfo.processInfo.environment
    (env["HOME"], env["ANDROID_AVD_HOME"], env["ANDROID_HOME"], env["ANDROID_SDK_ROOT"]) = (home, "\(home)/.android/avd", sdk, sdk)
    if !java.isEmpty { env["JAVA_HOME"] = java }
    // Each argument stays one word: "$@" is not read by the shell again.
    return Child.run(
        ["/bin/sh", "-c", #"echo no | "$0" "$@""#, "\(sdk)/cmdline-tools/latest/bin/avdmanager"] + arguments, env: env, timeout: 90)
}

/// `avdmanager list device`: phones, foldables and tablets, the ones most likely wanted first. Watches, TVs, cars
/// and the old generic sizes are left out. Nil when the tool said nothing useful.
func avdModels(_ said: Output) -> [Model]? {
    let found = said.text.matches(of: #/id: \d+ or "([a-z0-9_]+)"\s+Name: ([^\n]+)/#).compactMap { m -> Model? in
        let id = String(m.1)
        guard matches(id, #/pixel(_[a-z0-9_]+)?|(small|medium)_(phone|tablet)/#) else { return nil }
        let family: Model.Family = id.contains("fold") ? .foldable : isTablet(id) ? .tablet : .phone
        return Model(id: id, name: m.2.trimmingCharacters(in: .whitespaces).cut(to: 64), platform: .android, family: family, systems: [],
            // Google's list says no screen size; this holds for all of its 38 models.
            memBytes: footprint(leastRAM(isLarge: id.contains(#/fold|_pro|[^a]_xl|pixel_xl|pixel_tablet|medium_tablet|pixel_c$/#))))
    }
    func generation(_ id: String) -> Int { id.firstMatch(of: #/^pixel_(\d+)/#).flatMap { Int($0.1) } ?? 0 }
    let newest = found.map { generation($0.id) }.max() ?? 0
    func rank(_ id: String) -> Int {
        switch id {
        case _ where generation(id) == newest && newest > 0: 0
        case "pixel_\(newest - 1)": 1
        case "pixel_\(newest - 2)": 2
        case "pixel_tablet": 3
        case "small_phone": 4
        default: 100 - generation(id)
        }
    }
    let sorted = found.enumerated().sorted { (rank($0.element.id), $0.offset) < (rank($1.element.id), $1.offset) }.map(\.element)
    return sorted.isEmpty ? nil : sorted
}

/// An AVD name for a device's name: "Pixel 10 Pro" is Pixel_10_Pro, a second one Pixel_10_Pro_2. No dash, so it never
/// looks like a phone's or a simulator's id.
func freeAvdName(_ name: String, isTaken: (String) -> Bool) -> String {
    let words = name.replacing(#/[^A-Za-z0-9]+/#, with: "_").trimmingCharacters(in: CharacterSet(charactersIn: "_"))
    let base = words.isEmpty ? "Device" : String(words.prefix(48))
    return ([base] + (2...).lazy.prefix(200).map { "\(base)_\($0)" }).first { !isTaken($0) } ?? "\(base)_\(UUID().uuidString.prefix(8))"
}

/// A fresh config.ini made to run the image at `path`, with the name a person gave the device.
func pointed(_ text: String, at path: String, _ system: String, named name: String) -> String {
    let new = [
        "image.sysdir.1": "\(path)/", "target": system, "avd.ini.displayname": name,
    ]
    let kept = text.split(separator: "\n").filter { line in
        line.split(separator: "=").first.map { new[$0.trimmingCharacters(in: .whitespaces)] == nil } ?? true
    }
    return (kept.map(String.init) + new.sorted { $0.key < $1.key }.map { "\($0.key)=\($0.value)" }).joined(separator: "\n") + "\n"
}

// MARK: What is running

/// What a running emulator publishes about itself: its gRPC port and per-run token.
struct RunningEmulator {
    var avd: String
    var grpcPort: Int
    var grpcToken: String
    var consolePort: Int?
    var pid: pid_t = 0
}

/// One pid_<n>.ini discovery file; nil when it has no gRPC endpoint.
func parseDiscovery(_ text: String) -> RunningEmulator? {
    let values = ini(text)
    guard let port = values["grpc.port"].flatMap({ Int($0) }), port > 0, let token = values["grpc.token"], !token.isEmpty,
        // Its id is what the SDK calls it. The name is for people: "Pixel 8a" for Pixel_8a.
        let avd = values["avd.id"] ?? values["avd.name"]
    else { return nil }
    let serial = values["port.serial"].flatMap { Int($0) }.flatMap { $0 > 0 ? $0 : nil }
    return RunningEmulator(avd: avd, grpcPort: port, grpcToken: token, consolePort: serial)
}

/// What each emulator that runs wrote about itself. A crashed one leaves its file behind, so only a live process counts.
private func discoveries(_ home: String) -> [(pid: pid_t, text: String)] {
    let folder = "\(home)/Library/Caches/TemporaryItems/avd/running"
    let files = (try? FileManager.default.contentsOfDirectory(atPath: folder)) ?? []
    return files.compactMap { file in
        guard let m = file.wholeMatch(of: #/pid_(\d+)\.ini/#), let pid = pid_t(m.1), kill(pid, 0) == 0 || errno == EPERM,
            let text = try? String(contentsOfFile: "\(folder)/\(file)", encoding: .utf8)
        else { return nil }
        return (pid, text)
    }
}

/// Running emulators for this user. Each run writes a discovery file, and its token changes every boot.
func runningEmulators(_ home: String) -> [RunningEmulator] {
    discoveries(home).compactMap { pid, text in
        var found = parseDiscovery(text)
        found?.pid = pid
        return found
    }
}

/// AVDs that run without a token for us, as Android Studio starts them: they are used there, and left alone here.
func emulatorsElsewhere(_ home: String) -> Set<String> {
    Set(discoveries(home).filter { parseDiscovery($0.text) == nil }.flatMap { one in
        let values = ini(one.text)
        return [values["avd.name"], values["avd.id"]].compactMap(\.self)
    })
}
