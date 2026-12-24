import Foundation

/// How a foldable is held, by the wire's names.
public enum Posture: String, Decodable, Sendable { case closed, half, open }

/// One entry of `GET /v1/devices`, only the parts the app shows. The names are the wire's.
public struct RigDevice: Decodable, Sendable, Identifiable, Equatable {
    public enum Platform: String, Decodable, Sendable { case android, ios }
    public enum State: String, Decodable, Sendable { case off, booting, running, stopping }
    public enum Kind: String, Decodable, Sendable { case emulator, usb, simulator, wifi, iphone }

    public let avd: String
    public let name: String
    public let platform: Platform
    public let state: State
    public let api: Int?
    public let kind: Kind?
    public let os: String?
    /// Why it can't be used, in words for the person.
    public let detail: String?
    /// The ways it folds; nil for a device that doesn't.
    public let postures: [Posture]?

    public var id: String { avd }
    /// A real phone, the rig's or this Mac's: it is there or not, never started.
    public var isPhone: Bool { kind == .usb || isOnThisMac }
    /// A phone this Mac reaches itself; the rig knows nothing of it.
    public var isOnThisMac: Bool { kind == .wifi || kind == .iphone }
    /// An Android phone on this Mac's Wi-Fi.
    public init(phone id: String, name: String, api: Int?, isConnected: Bool = true) {
        (avd, self.name, platform, self.api, kind) = (id, name, .android, api, .wifi)
        state = isConnected ? .running : .off
        (os, detail, postures) = (nil, isConnected ? nil : "Disconnected", nil)
    }

    /// A real iPhone or iPad this Mac reaches itself.
    public init(iPhone id: String, name: String, os: String?, problem: String? = nil) {
        (avd, self.name, platform, api, kind) = (id, name, .ios, nil, .iphone)
        (self.os, detail, postures) = (os, problem, nil)
        state = problem == nil ? .running : .off
    }

    /// "iOS 27.0" or "API 36".
    public var system: String { os ?? api.map { "API \($0)" } ?? "" }
}

struct RigDeviceList: Decodable {
    let devices: [RigDevice]
}

/// `GET /v1/activity`: how many devices the rig's memory holds, and what each takes now.
public struct RigActivity: Decodable, Sendable, Equatable {
    public struct Capacity: Decodable, Sendable, Equatable {
        public let running: Int
        /// How many leave room for a build beside them.
        public let comfortable: Int
        public let max: Int
        /// What the running devices take together.
        public let devicesBytes: Int
    }

    /// As Activity Monitor splits it: used is app, wired and compressed.
    public struct Memory: Decodable, Sendable, Equatable {
        /// How hard macOS is working to find memory, which says more than how much is used.
        public enum Pressure: String, Decodable, Sendable { case normal, warn, critical }

        public let totalBytes: Int
        public let pressure: Pressure
        let appBytes, wiredBytes, compressedBytes: Int
        public init(totalBytes: Int, pressure: Pressure, appBytes: Int, wiredBytes: Int, compressedBytes: Int) {
            (self.totalBytes, self.pressure) = (totalBytes, pressure)
            (self.appBytes, self.wiredBytes, self.compressedBytes) = (appBytes, wiredBytes, compressedBytes)
        }
        public var usedBytes: Int { appBytes + wiredBytes + compressedBytes }
    }

    /// Nil on a rig without macmon.
    public struct Hardware: Decodable, Sendable, Equatable {
        public struct Heat: Decodable, Sendable, Equatable { public let cpu: Double? }
        public let tempC: Heat
    }

    public struct Workload: Decodable, Sendable, Equatable {
        public let id: String
        public let memBytes: Int
    }

    public let capacity: Capacity?
    public let memory: Memory?
    public let hardware: Hardware?
    public let workloads: [Workload]
    /// Set while someone at the rig has paused it; absent otherwise, and from an older mobilerigd.
    public let paused: Bool?
}

/// `GET /v1/rig`: how busy the rig is, and which Macs are paired with it.
public struct RigStatus: Decodable, Sendable, Equatable {
    public struct Peer: Decodable, Sendable, Equatable {
        public let name: String
        public let computer: String?
    }

    /// One line of the rig's audit log.
    public struct Event: Decodable, Sendable, Equatable {
        let t: String
        /// The wire's name for it, as "device.boot".
        public let action: String
        public let target: String
        public let ok: Bool
        /// The Mac that asked.
        public let by: String?

        public var time: Date? { try? Date(t, strategy: .iso8601.year().month().day().time(includingFractionalSeconds: true)) }
    }

    /// What a device takes, or would.
    public struct Memory: Decodable, Sendable, Equatable {
        public let avd: String
        let configuredBytes, expectedBytes: Int?

        /// The same sum as the rig's own (server/Sources/Server/Host.swift): an emulator takes more than its RAM.
        public var expected: Int? { expectedBytes ?? configuredBytes.map { $0 + 1_395_864_371 } }
    }

    /// Busy share of all cores, 0 to 1.
    public let cpu: Double
    /// How long mobilerigd has run, not the Mac.
    public let uptimeS: Int
    /// The rig's name in System Settings; an older mobilerigd does not say.
    public let computer: String?
    public let peers: [Peer]
    /// Newest first.
    public let activity: [Event]
    public let emulators: [Memory]?
}

/// `GET /v1/builds`, newest first.
public struct RigBuilds: Decodable, Sendable, Equatable {
    public struct Build: Decodable, Sendable, Equatable, Identifiable {
        public enum Status: String, Decodable, Sendable { case queued, running, passed, failed, canceled }
        public struct Artifact: Decodable, Sendable, Equatable {
            public let bytes: Int
            /// What to open once it is installed, when the rig could tell.
            public let appId: String?
        }

        public let id: Int
        public let project: String
        public let status: Status
        let queuedAt: Double
        let startedAt, finishedAt: Double?
        public let error: String?
        public let artifact: Artifact?

        public var isGoing: Bool { status == .queued || status == .running }
        /// By the rig's clock, as all its times are.
        public var began: Date { Date(timeIntervalSince1970: (startedAt ?? queuedAt) / 1000) }
        public var took: Duration? { finishedAt.map { .milliseconds($0 - (startedAt ?? queuedAt)) } }
    }

    /// What the rig has the source of.
    public let projects: [String]
    public let builds: [Build]
}

/// `GET /v1/builds/<id>/log`: the lines from one on, and where the next ones start.
public struct RigBuildLog: Decodable, Sendable, Equatable {
    public let build: RigBuilds.Build
    public let next: Int
    public let lines: [String]
}

/// How this Mac reaches the rig.
public struct RigReach: Sendable, Equatable {
    public let isThunderbolt: Bool
    /// One small question to the rig and its answer.
    public let ms: Double
    /// The version of the server that answered.
    public let server: String
}

/// The rig's answer to starting or stopping a device.
public struct ActionReply: Decodable, Sendable, Equatable {
    public let ok: Bool
    public let text: String
    /// The rig wants the person's yes first; ask, then send it again confirmed.
    public let confirm: Bool?
}
