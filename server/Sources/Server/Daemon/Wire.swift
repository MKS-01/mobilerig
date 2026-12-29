// The wire contract (docs/PROTOCOL.md): what mobilerigd says and what it accepts. Additive-only within a
// protocol version. The app has its own copy of the shapes it reads.
import Foundation

/// Bumped only for a breaking change.
public let protocolVersion = 1

public enum Limits {
    /// Largest JSON control message, in bytes, either direction.
    public static let controlMessageBytes = 64 * 1024
    /// Largest body of `POST /v1/builds`.
    public static let requestBodyBytes = 64 * 1024
    /// Log lines: longer tags and messages are cut by the sender, never rejected late.
    static let logTagChars = 64
    static let logMessageChars = 1000
    static let logLinesPerMessage = 200
    static let urlChars = 2000
    /// One piece of a tunnelled connection, either direction.
    static let tunnelMessageBytes = 64 * 1024
    /// Largest build upload, streamed to a file, never held in memory.
    public static let installBytes = 512 * 1024 * 1024
}

// MARK: Names

/// Whole-string match, one Unicode scalar at a time: a quote with a combining mark stays a quote.
func matches(_ text: String, _ pattern: Regex<some Any>) -> Bool {
    text.wholeMatch(of: pattern.matchingSemantics(.unicodeScalar)) != nil
}

enum Name {
    /// A device's id: an AVD name, "usb-<8 hex>" or "ios-<name>-<version>".
    static func isDevice(_ text: String) -> Bool { matches(text, #/[A-Za-z0-9][A-Za-z0-9._\-]{0,63}/#) }
    /// It names a folder on the rig, so no dot and no slash.
    static func isProject(_ text: String) -> Bool { matches(text, #/[A-Za-z0-9][A-Za-z0-9_\-]{0,47}/#) }
    static func isCallsign(_ text: String) -> Bool { matches(text, #/[a-z][a-z0-9\-]{0,31}/#) }
    /// An Android application id or an iOS bundle id; each adapter checks its own rule again.
    static func isPackage(_ text: String) -> Bool {
        text.utf8.count <= 128 && matches(text, #/[a-zA-Z0-9][a-zA-Z0-9_\-]*(\.[a-zA-Z0-9_\-]+)+/#)
    }
    /// A link reaches a device shell, so: a scheme, then no space, quote, backslash or backtick.
    static func isURL(_ text: String) -> Bool {
        guard text.utf16.count <= Limits.urlChars, let colon = text.firstIndex(of: ":") else { return false }
        guard matches(String(text[..<colon]), #/[a-zA-Z][a-zA-Z0-9+.\-]*/#) else { return false }
        let rest = text[text.index(after: colon)...].unicodeScalars
        return !rest.isEmpty
            && !rest.contains {
                $0.properties.isWhitespace || $0.value < 0x20 || $0.value == 0x7F || $0.value == 0xFEFF
                    || "'\"`\\".unicodeScalars.contains($0)
            }
    }
}

extension String {
    /// The first `count` characters, by UTF-16 length as the app and the old limits count.
    func cut(to count: Int) -> String {
        utf16.count <= count ? self : String(decoding: Array(utf16.prefix(count)), as: UTF16.self)
    }
}

// MARK: What mobilerigd says

/// Sent as `null` rather than left out, as the contract has it.
@propertyWrapper
public struct Null<Value: Encodable & Sendable>: Encodable, Sendable {
    public var wrappedValue: Value?
    public init(wrappedValue: Value?) { self.wrappedValue = wrappedValue }
    public func encode(to encoder: Swift.Encoder) throws {
        var container = encoder.singleValueContainer()
        if let wrappedValue { try container.encode(wrappedValue) } else { try container.encodeNil() }
    }
}

struct Hello: Encodable {
    let `protocol` = protocolVersion
    let daemon = "mobilerigd"
    let version: String
    let rig: String
    /// Where the rig can also be reached over Wi-Fi, while that is on.
    var wireless: String?
}

public enum Posture: String, Encodable, Sendable { case closed, half, open }

public struct Device: Encodable, Sendable {
    public enum Platform: String, Codable, Sendable { case android, ios }
    public enum State: String, Encodable, Sendable { case off, booting, running, stopping }
    /// Absent means an emulator.
    public enum Kind: String, Encodable, Sendable { case emulator, usb, simulator }

    public var avd: String
    public var name: String
    public var platform: Platform
    @Null public var api: Int?
    @Null public var abi: String?
    public var state: State
    public var kind: Kind?
    public var os: String?
    public var detail: String?
    public var postures: [Posture]?
    /// True on a tablet, whose name need not say so.
    public var tablet: Bool?

    public init(
        avd: String, name: String, platform: Platform, api: Int? = nil, abi: String? = nil, state: State,
        kind: Kind? = nil, os: String? = nil, detail: String? = nil, postures: [Posture]? = nil, tablet: Bool? = nil
    ) {
        (self.avd, self.name, self.platform, self.state) = (avd, name, platform, state)
        (self.kind, self.os, self.detail, self.postures) = (kind, os, detail, postures)
        (self.api, self.abi, self.tablet) = (api, abi, tablet)
    }
}

struct DeviceList: Encodable {
    let devices: [Device]
    /// Devices being made; absent when there are none.
    var adding: [Addition]?
    @Null var active: String?
    /// True while the rig is paused, else absent.
    var paused: Bool?
}

struct ActionReply: Encodable {
    let ok: Bool
    let text: String
    var confirm: Bool?
}

public struct AuditRecord: Codable, Sendable {
    public var t: String
    public var action: String
    public var target: String
    public var ok: Bool
    public var by: String?

    var fits: Bool {
        t.utf16.count <= 32 && action.utf16.count <= 32 && target.utf16.count <= 200 && (by?.utf16.count ?? 0) <= 32
    }
}

public struct HostMemory: Encodable, Sendable {
    public enum Pressure: String, Encodable, Sendable { case normal, warn, critical }
    public var totalBytes: Int
    public var appBytes: Int
    public var wiredBytes: Int
    public var compressedBytes: Int
    public var cachedBytes: Int
    public var swapUsedBytes: Int
    public var pressure: Pressure
    var usedBytes: Int { appBytes + wiredBytes + compressedBytes }

    public init(
        totalBytes: Int, appBytes: Int, wiredBytes: Int, compressedBytes: Int, cachedBytes: Int,
        swapUsedBytes: Int, pressure: Pressure
    ) {
        (self.totalBytes, self.appBytes, self.wiredBytes) = (totalBytes, appBytes, wiredBytes)
        (self.compressedBytes, self.cachedBytes) = (compressedBytes, cachedBytes)
        (self.swapUsedBytes, self.pressure) = (swapUsedBytes, pressure)
    }
}

public struct DeviceMemory: Encodable, Sendable {
    public var avd: String
    public var name: String
    public var running: Bool
    @Null public var usedBytes: Int?
    @Null public var configuredBytes: Int?
    public var expectedBytes: Int?
    /// The same with all of iOS.
    public var wholeBytes: Int?

    public init(
        avd: String, name: String, running: Bool, usedBytes: Int? = nil, configuredBytes: Int? = nil,
        expectedBytes: Int? = nil, wholeBytes: Int? = nil
    ) {
        (self.avd, self.name, self.running) = (avd, name, running)
        (self.expectedBytes, self.wholeBytes) = (expectedBytes, wholeBytes)
        (self.usedBytes, self.configuredBytes) = (usedBytes, configuredBytes)
    }
}

struct StreamFigures: Encodable {
    let fps: Double
    let mbps: Double
}

public struct Workload: Encodable, Sendable {
    public enum Kind: String, Encodable, Sendable { case emulator, simulator, usb, build, system }
    public enum State: String, Encodable, Sendable { case running, connected, working }
    public var id: String
    public var name: String
    public var kind: Kind
    public var state: State
    public var memBytes: Int
    @Null public var cpuPct: Int?
    @Null public var gpuPct: Int?
    @Null var stream: StreamFigures?
    @Null public var upS: Int?

    public init(id: String, name: String, kind: Kind, state: State, memBytes: Int, cpuPct: Int? = nil, gpuPct: Int? = nil, upS: Int? = nil) {
        (self.id, self.name, self.kind, self.state, self.memBytes) = (id, name, kind, state, memBytes)
        (self.cpuPct, self.gpuPct, self.upS) = (cpuPct, gpuPct, upS)
        stream = nil
    }
}

extension StreamFigures: Sendable {}

public struct Hardware: Encodable, Sendable {
    public struct Cluster: Encodable, Sendable {
        var pct: Double
        var mhz: Int
        var cores: Int
        /// The kind of core: `E`, `P` or `S`.
        var label: String
    }
    public struct GPU: Encodable, Sendable {
        var pct: Double
        var mhz: Int
    }
    public struct Power: Encodable, Sendable {
        var cpuW: Double
        var gpuW: Double
        @Null var mediaW: Double?
        var totalW: Double
    }
    public struct Heat: Encodable, Sendable {
        @Null var cpu: Int?
        @Null var gpu: Int?
    }
    var chip: String
    @Null var gpuCores: Int?
    var p: Cluster
    var e: Cluster
    var gpu: GPU
    var power: Power
    var tempC: Heat
    @Null var fansRpm: Int?
}

public struct Capacity: Encodable, Sendable {
    public var running: Int
    public var comfortable: Int
    public var max: Int
    public var footprintBytes: Int
    public var baselineBytes: Int
    public var reserveBytes: Int
    public var devicesBytes: Int
    public var totalBytes: Int
}

struct Activity: Encodable {
    let rig: String
    @Null var hardware: Hardware?
    @Null var memory: HostMemory?
    @Null var capacity: Capacity?
    let workloads: [Workload]
    var paused: Bool?
}

struct RigStatus: Encodable {
    struct Peer: Encodable {
        let name: String
        let key: String
        var computer: String?
    }
    let rig: String
    let version: String
    let key: String
    var computer: String?
    let uptimeS: Int
    let source: String
    let cpu: Double
    let memUsedBytes: Int
    let memTotalBytes: Int
    var memory: HostMemory?
    var emulators: [DeviceMemory]?
    let peers: [Peer]
    let activity: [AuditRecord]
}

public struct Build: Codable, Sendable {
    public enum Status: String, Codable, Sendable { case queued, running, passed, failed, canceled }
    public struct Artifact: Codable, Sendable {
        public var name: String
        public var bytes: Int
        public var appId: String?
    }
    public var id: Int
    public var project: String
    /// Absent in a record from before iOS builds: Android.
    public var platform: Device.Platform?
    public var status: Status
    /// Times are ms since the Unix epoch, on the rig's clock.
    public var queuedAt: Int
    public var startedAt: Int?
    public var finishedAt: Int?
    public var error: String?
    public var artifact: Artifact?
    public var by: String?

    var isDone: Bool { status != .queued && status != .running }
}

public struct BuildList: Encodable, Sendable {
    public var projects: [String]
    /// What each project's recipe builds for. One whose recipe can't be read is not in it.
    public var platforms: [String: [Device.Platform]]
    public var builds: [Build]
    /// The settings files a Mac sends with a project are deleted after its builds. One from before that keeps them.
    let clearsConfig = true
}

public struct BuildReply: Encodable, Sendable {
    public var ok: Bool
    public var text: String
    public var id: Int?
}

public struct BuildLog: Encodable, Sendable {
    public var build: Build
    public var from: Int
    public var next: Int
    public var lines: [String]
}

public struct LogLine: Encodable, Hashable, Sendable {
    public enum Level: String, Encodable, Sendable { case V, D, I, W, E, F }
    public var t: Int
    public var level: Level
    public var tag: String
    public var pid: Int
    public var msg: String

    public init(t: Int, level: Level, tag: String, pid: Int, msg: String) {
        (self.t, self.level, self.pid) = (t, level, pid)
        (self.tag, self.msg) = (tag.cut(to: Limits.logTagChars), msg.cut(to: Limits.logMessageChars))
    }
}

func json(_ value: some Encodable) -> Data {
    let encoder = JSONEncoder()
    encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
    // Every type here is strings, numbers and booleans; a failure would be a bug to see.
    return (try? encoder.encode(value)) ?? Data("{}".utf8)
}

/// Messages on `/v1/stream`, `/v1/tunnel` and `/v1/git`, rig -> Mac.
enum Outgoing {
    static func pong(_ id: Int) -> String { text(["type": "pong", "id": id]) }
    /// Asks a Mac on Wi-Fi to answer each picture with `seen`.
    static let pace = text(["type": "pace"])
    /// The device's log is off until this Mac asks for it. Only to one that said it can ask.
    static let logsOff = text(["type": "logs", "on": false])
    /// On `/v1/tunnel?port=`: the port is open. On `/v1/git?project=`: builds may ask.
    static let ready = text(["type": "ready"])
    /// On `/v1/tunnel?port=`: a device connected, and the Mac may open `/v1/tunnel/<id>`.
    static func open(_ id: String) -> String { text(["type": "open", "id": id]) }
    /// On `/v1/git?project=`: a build asks for a GitHub repo, and the Mac may open `/v1/git/<id>`.
    static func read(_ id: String, _ repo: String) -> String { text(["type": "read", "id": id, "repo": repo]) }
    static func device(_ avd: String?) -> String { text(["type": "device", "avd": avd ?? NSNull()]) }
    static func notice(error: Bool, _ words: String) -> String {
        text(["type": "notice", "level": error ? "error" : "info", "text": Place.words(words).cut(to: 500)])
    }

    private static func text(_ fields: [String: Any]) -> String {
        let data = (try? JSONSerialization.data(withJSONObject: fields, options: [.withoutEscapingSlashes])) ?? Data()
        return String(decoding: data, as: UTF8.self)
    }
}

/// Splits lines into `log` messages that each fit the wire's size and count limits.
func logBatches(_ lines: [LogLine]) -> [String] {
    // Headroom under the control limit for the envelope.
    let room = Limits.controlMessageBytes - 4096
    var out: [String] = [], batch: [String] = [], bytes = 0
    func emit() {
        if !batch.isEmpty { out.append("{\"type\":\"log\",\"lines\":[\(batch.joined(separator: ","))]}") }
        (batch, bytes) = ([], 0)
    }
    for line in lines {
        let one = json(line)
        if batch.count >= Limits.logLinesPerMessage || bytes + one.count + 1 > room { emit() }
        batch.append(String(decoding: one, as: UTF8.self))
        bytes += one.count + 1
    }
    emit()
    return out
}

/// A binary video message: kind 1, flags, capture time in microseconds (big-endian), one Annex-B unit.
func videoMessage(key: Bool, captureUs: UInt64, data: Data) -> Data {
    var out = Data([1, key ? 1 : 0])
    out.reserveCapacity(10 + data.count)
    withUnsafeBytes(of: captureUs.bigEndian) { out.append(contentsOf: $0) }
    out.append(data)
    return out
}

// MARK: What mobilerigd accepts

/// A message from a Mac. Anything else, an extra key included, ends the session.
enum ControlMessage: Equatable {
    case ping(Int)
    case touch(id: Int, x: Double, y: Double, down: Bool)
    case key(String)
    case rotate(landscape: Bool)
    case posture(Posture)
    case openUrl(String)
    case app(action: String, package: String)
    case select(String?)
    /// A picture has arrived. Sent only after `pace`.
    case seen
    /// It lost its place and needs a key frame. Sent only after `pace`.
    case refresh
    /// Whether it wants the device's log.
    case logs(on: Bool)
    /// Real, but only ever rig -> Mac.
    case rigOnly(String)

    enum Refusal: Error, Equatable {
        case tooLarge, notJSON, malformed
        var reason: String {
            switch self {
            case .tooLarge: "message too large"
            case .notJSON: "not JSON"
            case .malformed: "unknown or malformed"
            }
        }
    }

    static func parse(_ data: Data) throws(Refusal) -> ControlMessage {
        guard data.count <= Limits.controlMessageBytes else { throw .tooLarge }
        guard let value = try? JSONSerialization.jsonObject(with: data, options: [.fragmentsAllowed]) else { throw .notJSON }
        guard let object = value as? [String: Any], let type = object["type"] as? String else { throw .malformed }

        /// Exactly these keys beside `type`.
        func only(_ keys: Set<String>) throws(Refusal) {
            guard Set(object.keys) == keys.union(["type"]) else { throw .malformed }
        }
        func number(_ key: String) -> Double? {
            guard let n = object[key] as? NSNumber, CFGetTypeID(n) != CFBooleanGetTypeID() else { return nil }
            return n.doubleValue
        }
        func whole(_ key: String, _ range: ClosedRange<Int>) throws(Refusal) -> Int {
            guard let n = number(key), n == n.rounded(), n >= Double(range.lowerBound), n <= Double(range.upperBound)
            else { throw .malformed }
            return Int(n)
        }
        func bool(_ key: String) throws(Refusal) -> Bool {
            guard let n = object[key] as? NSNumber, CFGetTypeID(n) == CFBooleanGetTypeID() else { throw .malformed }
            return n.boolValue
        }
        func fraction(_ key: String) throws(Refusal) -> Double {
            guard let n = number(key), (0...1).contains(n) else { throw .malformed }
            return n
        }
        func string(_ key: String, _ isValid: (String) -> Bool) throws(Refusal) -> String {
            guard let text = object[key] as? String, isValid(text) else { throw .malformed }
            return text
        }

        switch type {
        case "ping", "pong":
            try only(["id"])
            let id = try whole("id", 0...(1 << 53))
            return type == "ping" ? .ping(id) : .rigOnly(type)
        case "touch":
            try only(["id", "x", "y", "down"])
            return .touch(id: try whole("id", 0...9), x: try fraction("x"), y: try fraction("y"), down: try bool("down"))
        case "key":
            try only(["key"])
            return .key(try string("key") { matches($0, #/[\x20-\x7e]{1,24}/#) })
        case "rotate":
            try only(["to"])
            return .rotate(landscape: try string("to") { ["portrait", "landscape"].contains($0) } == "landscape")
        case "posture":
            try only(["to"])
            guard let to = Posture(rawValue: try string("to") { _ in true }) else { throw .malformed }
            return .posture(to)
        case "openUrl":
            try only(["url"])
            return .openUrl(try string("url", Name.isURL))
        case "app":
            try only(["action", "package"])
            return .app(
                action: try string("action") { ["launch", "stop", "clear", "uninstall"].contains($0) },
                package: try string("package", Name.isPackage))
        case "select":
            try only(["avd"])
            if object["avd"] is NSNull { return .select(nil) }
            return .select(try string("avd", Name.isDevice))
        case "seen":
            try only([])
            return .seen
        case "refresh":
            try only([])
            return .refresh
        case "logs":
            try only(["on"])
            return .logs(on: try bool("on"))
        case "log", "notice", "device", "drive", "pace":
            return .rigOnly(type)
        default:
            throw .malformed
        }
    }
}

/// A request's body as an object with none but these keys. Nil for anything else.
func fields(_ body: Data, _ allowed: Set<String>) -> [String: Any]? {
    guard let object = (try? JSONSerialization.jsonObject(with: body)) as? [String: Any], allowed.isSuperset(of: object.keys) else { return nil }
    return object
}

/// The body of a build request: a project's name and nothing else.
func projectName(inRequest body: Data) -> String? {
    guard let project = fields(body, ["project"])?["project"] as? String, Name.isProject(project) else { return nil }
    return project
}

/// The body of `POST /v1/builds`: a project the rig has, and which of its apps. Nothing else.
struct BuildRequest {
    let project: String
    let platform: Device.Platform?

    init?(request body: Data) {
        guard let object = fields(body, ["project", "platform"]), let project = object["project"] as? String, Name.isProject(project)
        else { return nil }
        let platform = (object["platform"] as? String).flatMap(Device.Platform.init)
        guard platform != nil || object["platform"] == nil else { return nil }
        (self.project, self.platform) = (project, platform)
    }
}

/// The body of a delete: the key of the device the person was asked about.
func deleteKey(inRequest body: Data) -> String? {
    guard let key = fields(body, ["key"])?["key"] as? String, matches(key, #/[0-9a-f]{16}/#) else { return nil }
    return key
}
