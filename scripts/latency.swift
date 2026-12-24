// How long the rig takes to show a touch: from sending it until the video frame that shows it
// has arrived. Frames are decoded and the pixels under the finger compared, because a still
// picture's frames are not small: the encoder goes on sharpening it. It runs as this paired Mac, with its own key, over the same link as the app. It does
// not include the app's decoding and drawing, so it is for comparing one server with another,
// not glass-to-glass.
//
//   make latency            (RIG=rig-alpha DEVICE=<id> to choose; the default is the first emulator)
//   RIG_HOST=<name>.local make latency      over Wi-Fi, while the cable is out
//
// A simulator has no pointer overlay, so for one only the moving picture is measured.
//
// It boots the emulator if it is off, turns Android's pointer overlay on while it measures (so
// that a touch changes the picture at once, whatever app is in front) and turns it off again.
import CoreMedia
import CoreVideo
import CryptoKit
import Foundation
import Security
import Synchronization
import VideoToolbox

let arguments = Array(CommandLine.arguments.dropFirst())
let rig = arguments.first ?? "rig-alpha"
let wanted = arguments.dropFirst().first

func fail(_ why: String) -> Never {
    FileHandle.standardError.write(Data("latency: \(why)\n".utf8))
    exit(1)
}

// MARK: The link, as apps/mac/Sources/MobileRigStream/RigLink.swift makes it

let home = URL.homeDirectory.appending(path: ".mobilerig")
func pem(_ path: String) -> String {
    guard let text = try? String(contentsOf: home.appending(path: path), encoding: .utf8) else {
        fail("This Mac is not paired with \(rig): ~/.mobilerig/\(path) is missing.")
    }
    return text
}
func der(_ pem: String) -> Data? {
    Data(base64Encoded: pem.split(whereSeparator: \.isNewline).filter { !$0.hasPrefix("-----") }.joined())
}
guard let ownDER = der(pem("identity.crt")), let own = SecCertificateCreateWithData(nil, ownDER as CFData),
    let pinnedDER = der(pem("rigs/\(rig).crt")),
    let key = try? P256.Signing.PrivateKey(pemRepresentation: pem("identity.key")),
    let secKey = SecKeyCreateWithData(
        key.x963Representation as CFData,
        [kSecAttrKeyType: kSecAttrKeyTypeECSECPrimeRandom, kSecAttrKeyClass: kSecAttrKeyClassPrivate] as CFDictionary, nil),
    let identity = SecIdentityCreate(nil, own, secKey)
else { fail("This Mac's identity in ~/.mobilerig can't be read.") }

final class Pinned: NSObject, URLSessionDelegate, URLSessionTaskDelegate, @unchecked Sendable {
    let identity: SecIdentity
    let rig: Data
    init(identity: SecIdentity, rig: Data) { (self.identity, self.rig) = (identity, rig) }
    func urlSession(_: URLSession, didReceive challenge: URLAuthenticationChallenge) async
        -> (URLSession.AuthChallengeDisposition, URLCredential?)
    {
        switch challenge.protectionSpace.authenticationMethod {
        case NSURLAuthenticationMethodServerTrust:
            guard let trust = challenge.protectionSpace.serverTrust,
                let leaf = (SecTrustCopyCertificateChain(trust) as? [SecCertificate])?.first,
                SecCertificateCopyData(leaf) as Data == rig
            else { return (.cancelAuthenticationChallenge, nil) }
            return (.useCredential, URLCredential(trust: trust))
        case NSURLAuthenticationMethodClientCertificate:
            return (.useCredential, URLCredential(identity: identity, certificates: nil, persistence: .none))
        default: return (.cancelAuthenticationChallenge, nil)
        }
    }
}

func run(_ program: String, _ args: [String]) throws -> String {
    let process = Process()
    process.executableURL = URL(filePath: program)
    process.arguments = args
    let out = Pipe()
    process.standardOutput = out
    process.standardInput = FileHandle.nullDevice
    try process.run()
    let data = try out.fileHandleForReading.readToEnd() ?? Data()
    process.waitUntilExit()
    guard process.terminationStatus == 0 else { fail("\(program) failed.") }
    return String(decoding: data, as: UTF8.self)
}

let sshConfig = try run("/usr/bin/ssh", ["-G", "-o", "RequestTTY=no", rig])
/// The rig's name on Wi-Fi, in place of its address on the cable.
let wireless = ProcessInfo.processInfo.environment["RIG_HOST"].flatMap { $0.isEmpty ? nil : $0 }
guard let host = wireless ?? sshConfig.firstMatch(of: #/(?m)^hostname (\S+)$/#).map({ String($0.1) }) else {
    fail("ssh has no address for \(rig).")
}

let configuration = URLSessionConfiguration.ephemeral
configuration.tlsMinimumSupportedProtocolVersion = .TLSv13
configuration.connectionProxyDictionary = [:]
configuration.timeoutIntervalForRequest = 60
let session = URLSession(configuration: configuration, delegate: Pinned(identity: identity, rig: pinnedDER), delegateQueue: nil)

func ask(_ path: String, method: String = "GET") async throws -> [String: Any] {
    var request = URLRequest(url: URL(string: "https://\(host):7412\(path)")!)
    request.httpMethod = method
    let (data, _) = try await session.data(for: request)
    return try JSONSerialization.jsonObject(with: data) as? [String: Any] ?? [:]
}

// MARK: Numbers

func line(_ name: String, _ ms: [Double]) {
    guard !ms.isEmpty else { return print("\(name): no samples") }
    let sorted = ms.sorted()
    func at(_ q: Double) -> Double { sorted[min(sorted.count - 1, Int(q * Double(sorted.count)))] }
    print(String(format: "%@: median %.1f ms, p90 %.1f, p99 %.1f, min %.1f, max %.1f (n=%d)",
        name, at(0.5), at(0.9), at(0.99), sorted[0], sorted[sorted.count - 1], sorted.count))
}
let clock = ContinuousClock()
func milliseconds(_ duration: Duration) -> Double { duration / .milliseconds(1) }

// MARK: The rig

var round: [Double] = []
var version = ""
for _ in 0..<21 {
    let asked = clock.now
    version = try await ask("/v1/hello")["version"] as? String ?? "?"
    round.append(milliseconds(clock.now - asked))
}
round.removeFirst()  // the first one pays for the TLS handshake
print("server \(version)")
line("hello round trip", round)

func devices() async throws -> [[String: Any]] { try await ask("/v1/devices")["devices"] as? [[String: Any]] ?? [] }
let all = try await devices()
/// The one asked for, else the first emulator: those have no "kind".
func isWanted(_ device: [String: Any]) -> Bool {
    if let wanted { return device["avd"] as? String == wanted }
    return device["platform"] as? String == "android" && device["kind"] == nil
}
guard let device = all.first(where: isWanted), let avd = device["avd"] as? String else { fail("No such emulator on the rig.") }
if device["state"] as? String != "running" {
    print("booting \(avd)")
    if device["state"] as? String == "off" {
        let reply = try await ask("/v1/devices/\(avd)/boot?confirm=1", method: "POST")
        guard reply["ok"] as? Bool == true else { fail(reply["text"] as? String ?? "It did not boot.") }
    }
    let limit = clock.now + .seconds(240)
    while try await devices().first(where: { $0["avd"] as? String == avd })?["state"] as? String != "running" {
        guard clock.now < limit else { fail("\(avd) did not boot.") }
        try await Task.sleep(for: .seconds(3))
    }
    try await Task.sleep(for: .seconds(20))  // the launcher is still drawing
}

let isAndroid = device["platform"] as? String == "android"
let adb = "cd /tmp && sudo -n -u _mobilerig env HOME=/var/mobilerig /opt/homebrew/share/android-commandlinetools/platform-tools/adb -e"
func overlay(_ on: Bool) throws {
    guard isAndroid else { return }
    _ = try run("/usr/bin/ssh", ["-T", "-o", "BatchMode=yes"] + (wireless.map { ["-o", "HostName=\($0)"] } ?? []) + [rig, "\(adb) shell settings put system pointer_location \(on ? 1 : 0)"])
}

// MARK: The stream

/// The brightness of a square around the point the taps go to.
struct Frame: Sendable {
    let at: ContinuousClock.Instant
    /// When the rig sent it, in ms on its own clock.
    let made: Double
    let bytes: Int
    let patch: [UInt8]
}
let tap = (x: 0.5, y: 0.45)
let side = 32

/// The same decoding as apps/mac/Sources/MobileRigStream, cut to what a measurement needs.
final class Decoder {
    private var format: CMVideoFormatDescription?
    private var session: VTDecompressionSession?
    private var parameters: [Data] = []

    func patch(annexB: [UInt8]) -> [UInt8]? {
        var starts: [(code: Int, nal: Int)] = []
        var i = 0
        while i + 2 < annexB.count {
            if annexB[i] == 0, annexB[i + 1] == 0, annexB[i + 2] == 1 {
                starts.append((i > 0 && annexB[i - 1] == 0 ? i - 1 : i, i + 3))
                i += 3
            } else {
                i += 1
            }
        }
        var body: [UInt8] = [], sets: [Data] = []
        for (index, start) in starts.enumerated() {
            let nal = annexB[start.nal..<(index + 1 < starts.count ? starts[index + 1].code : annexB.count)]
            guard let header = nal.first else { continue }
            switch header & 0x1f {
            case 7, 8: sets.append(Data(nal))
            case 9: continue
            default:
                withUnsafeBytes(of: UInt32(nal.count).bigEndian) { body.append(contentsOf: $0) }
                body.append(contentsOf: nal)
            }
        }
        if sets.count == 2, sets != parameters,
            let made = try? CMVideoFormatDescription(h264ParameterSets: sets, nalUnitHeaderLength: 4)
        {
            (parameters, format) = (sets, made)
            VTDecompressionSessionCreate(
                allocator: nil, formatDescription: made, decoderSpecification: nil,
                imageBufferAttributes: [kCVPixelBufferPixelFormatTypeKey: kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange] as CFDictionary,
                outputCallback: nil, decompressionSessionOut: &session)
        }
        guard let format, let session, !body.isEmpty, let block = try? CMBlockBuffer(length: body.count),
            (try? body.withUnsafeBytes { try block.replaceDataBytes(with: $0) }) != nil,
            let sample = try? CMSampleBuffer(
                dataBuffer: block, formatDescription: format, numSamples: 1, sampleTimings: [], sampleSizes: [body.count])
        else { return nil }
        nonisolated(unsafe) var found: [UInt8]?
        VTDecompressionSessionDecodeFrame(session, sampleBuffer: sample, flags: [], infoFlagsOut: nil) { _, _, picture, _, _ in
            guard let picture else { return }
            CVPixelBufferLockBaseAddress(picture, .readOnly)
            defer { CVPixelBufferUnlockBaseAddress(picture, .readOnly) }
            guard let base = CVPixelBufferGetBaseAddressOfPlane(picture, 0)?.assumingMemoryBound(to: UInt8.self) else { return }
            let stride = CVPixelBufferGetBytesPerRowOfPlane(picture, 0)
            let left = Int(tap.x * Double(CVPixelBufferGetWidthOfPlane(picture, 0))) - side / 2
            let top = Int(tap.y * Double(CVPixelBufferGetHeightOfPlane(picture, 0))) - side / 2
            found = (0..<side * side).map { base[(top + $0 / side) * stride + left + $0 % side] }
        }
        return found
    }
}

let frames = Mutex<[Frame]>([])
let socket = session.webSocketTask(with: URL(string: "wss://\(host):7412/v1/stream")!)
socket.maximumMessageSize = 2 * 1024 * 1024
socket.resume()
let paced = Mutex(false)
let keys = Mutex<[Int]>([])
/// Pings on the same connection: what the link itself does, whatever the picture is.
let pinged = Mutex<[Int: ContinuousClock.Instant]>([:])
let pongs = Mutex<[(at: ContinuousClock.Instant, ms: Double)]>([])
let pinger = Task.detached { [socket] in
    var id = 0
    while !Task.isCancelled {
        try await Task.sleep(for: paced.withLock { $0 } ? .milliseconds(50) : .seconds(1))
        pinged.withLock { $0[id] = clock.now }
        try await socket.send(.string(#"{"type":"ping","id":\#(id)}"#))
        id += 1
    }
}
let reader = Task.detached { [socket] in
    let decoder = Decoder()
    while !Task.isCancelled {
        let message = try await socket.receive()
        if case .string(let text) = message, text.contains(#""type":"pace""#) { paced.withLock { $0 = true } }
        if case .string(let text) = message, text.contains(#""type":"pong""#), let id = text.firstMatch(of: #/"id":(\d+)/#).flatMap({ Int($0.1) }),
            let sent = pinged.withLock({ $0.removeValue(forKey: id) })
        {
            pongs.withLock { $0.append((clock.now, milliseconds(clock.now - sent))) }
        }
        guard case .data(let data) = message, data.count > 10 else { continue }
        let at = clock.now
        let made = Double(data.dropFirst(2).prefix(8).reduce(UInt64(0)) { $0 << 8 | UInt64($1) }) / 1000
        // As the app does on Wi-Fi: the rig paces the picture by these.
        if paced.withLock({ $0 }) { try await socket.send(.string(#"{"type":"seen"}"#)) }
        if data[data.startIndex + 1] & 1 == 1 { keys.withLock { $0.append(data.count) } }
        guard let patch = decoder.patch(annexB: Array(data.dropFirst(10))) else { continue }
        frames.withLock { $0.append(Frame(at: at, made: made, bytes: data.count, patch: patch)) }
    }
}
func send(_ message: [String: Any]) async throws {
    try await socket.send(.string(String(decoding: JSONSerialization.data(withJSONObject: message), as: UTF8.self)))
}
func touch(_ x: Double, _ y: Double, down: Bool) async throws {
    try await send(["type": "touch", "id": 0, "x": x, "y": y, "down": down])
}
/// How far two squares are apart, per pixel.
func difference(_ a: [UInt8], _ b: [UInt8]) -> Double {
    Double(zip(a, b).reduce(0) { $0 + abs(Int($1.0) - Int($1.1)) }) / Double(a.count)
}

try overlay(true)
try await send(["type": "select", "avd": avd])
try await send(["type": "key", "key": "GoHome"])
try await Task.sleep(for: .seconds(4))

func seen() -> Int { frames.withLock { $0.count } }
func latest() -> [UInt8] { frames.withLock { $0.last?.patch ?? [] } }

// What a still picture does on its own, so that sharpening is not taken for a touch.
var steady = latest()
guard !steady.isEmpty else { fail("The rig sends no video.") }
var noise = 0.0
for _ in 0..<8 {
    try await Task.sleep(for: .milliseconds(500))
    noise = max(noise, difference(latest(), steady))
    steady = latest()
}
let threshold = max(2.0, noise * 3)
print(String(format: "still picture moves %.2f of 255 per pixel, a touch counts from %.2f", noise, threshold))

/// Sends a touch and waits for the first frame that shows it.
func response(down: Bool) async throws -> Double? {
    let from = seen()
    let before = latest()
    let sent = clock.now
    try await touch(tap.x, tap.y, down: down)
    while clock.now - sent < .seconds(1) {
        if let hit = frames.withLock({ $0.dropFirst(from).first { difference($0.patch, before) > threshold } }) {
            return milliseconds(hit.at - sent)
        }
        try await Task.sleep(for: .microseconds(500))
    }
    return nil
}

var taps: [Double] = []
var missed = 0
for _ in 0..<(isAndroid ? 30 : 0) {
    if let ms = try await response(down: true) { taps.append(ms) } else { missed += 1 }
    try await Task.sleep(for: .milliseconds(150))
    try await touch(tap.x, tap.y, down: false)
    // Never in step with the half-second repeat of a still picture.
    try await Task.sleep(for: .milliseconds(Int.random(in: 700...1300)))
}
if isAndroid { line("touch to the frame that shows it", taps) }
if missed > 0 { print("missed \(missed) of 30") }

// A finger that keeps moving: how many pictures a second get through.
let dragged = seen()
let keysBefore = keys.withLock { $0.count }
let began = clock.now
var step = 0
while clock.now - began < .seconds(16) {
    // Side to side at one speed: where a finger slows down there is nothing new to draw, and that is no stall.
    let along = Double(step % 80) / 40
    try await touch(0.2 + 0.6 * (along < 1 ? along : 2 - along), 0.5, down: true)
    step += 1
    try await Task.sleep(for: .milliseconds(16))
}
try await touch(0.5, 0.5, down: false)
let moving = frames.withLock { Array($0.dropFirst(dragged)) }.filter { $0.at - began > .seconds(1) && $0.at - began < .seconds(16) }
let gaps = zip(moving.dropFirst(), moving).map { milliseconds($0.at - $1.at) }
print(String(format: "moving: %.1f frames a second, %.1f Mbit/s", Double(moving.count) / 15,
    Double(moving.reduce(0) { $0 + $1.bytes }) * 8 / 15 / 1_000_000))
line("gap between frames", gaps)
/// A stall is the link's own when a ping under way in it was late too.
let link = pongs.withLock { $0.filter { $0.at > began } }
line("ping while moving", link.map(\.ms))
let ours = zip(moving.dropFirst(), moving).filter { next, last in
    milliseconds(next.at - last.at) > 100 && !link.contains { $0.ms > 50 && $0.at > last.at && $0.at - .milliseconds($0.ms) < next.at }
}
print("stalls over 100 ms with the link itself quick: \(ours.count)")
line("gap between frames as the rig sent them", zip(moving.dropFirst(), moving).map { $0.made - $1.made })
// The two clocks differ, so this is over the quickest one.
let quickest = moving.map { milliseconds($0.at - began) - $0.made }.min() ?? 0
line("frame's way here, over the quickest", moving.map { milliseconds($0.at - began) - $0.made - quickest })
let full = keys.withLock { Array($0.dropFirst(keysBefore)) }
print("stalls over 100 ms: \(gaps.filter { $0 > 100 }.count), key frames: \(full.count), \(full.reduce(0, +) / max(1, full.count) / 1000) KB each")

try await send(["type": "key", "key": "GoHome"])
reader.cancel()
pinger.cancel()
socket.cancel(with: .goingAway, reason: nil)
try overlay(false)
exit(0)
