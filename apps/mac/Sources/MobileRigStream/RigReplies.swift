import Foundation
import MobileRigShared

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
    /// Said by the rig; an older one leaves it out, and then the name has to do.
    public let tablet: Bool?
    public var isTablet: Bool { tablet ?? (name.contains("iPad") || name.contains("Tablet")) }

    public var id: String { avd }
    /// A real phone, the rig's or this Mac's: it is there or not, never started.
    public var isPhone: Bool { kind == .usb || isOnThisMac }
    /// Made for testing, with nothing of anyone's on it. The rig leaves an emulator's kind out, and always says a real phone's.
    public var isVirtual: Bool { kind == nil || kind == .emulator || kind == .simulator }
    /// A phone this Mac reaches itself; the rig knows nothing of it.
    public var isOnThisMac: Bool { kind == .wifi || kind == .iphone }
    /// An Android phone on this Mac's Wi-Fi.
    public init(phone id: String, name: String, api: Int?, isConnected: Bool = true) {
        (avd, self.name, platform, self.api, kind) = (id, name, .android, api, .wifi)
        state = isConnected ? .running : .off
        (os, detail, postures, tablet) = (nil, isConnected ? nil : "Disconnected", nil, nil)
    }

    /// A real iPhone or iPad this Mac reaches itself.
    public init(iPhone id: String, name: String, os: String?, problem: String? = nil) {
        (avd, self.name, platform, api, kind) = (id, name, .ios, nil, .iphone)
        (self.os, detail, postures, tablet) = (os, problem, nil, nil)
        state = problem == nil ? .running : .off
    }

    /// An app in droidsim on this Mac: its window is a device's.
    public init(droidsim id: String, name: String, isRunning: Bool) {
        (avd, self.name, platform, api, kind) = (id, name, .android, 37, nil)
        (os, detail, postures, tablet) = (nil, nil, nil, nil)
        state = isRunning ? .running : .off
    }

    /// "iOS 27.0" or "API 36".
    public var system: String { os ?? api.map { "API \($0)" } ?? "" }
}

public struct RigDeviceList: Decodable, Sendable {
    public let devices: [RigDevice]
    /// Devices being made; an older mobilerigd makes none.
    let adding: [RigAddition]?
    public var additions: [RigAddition] { adding ?? [] }
    /// Someone at the rig paused it. An older mobilerigd says so only in its activity.
    public let paused: Bool?
}

/// One device on its way.
public struct RigAddition: Decodable, Sendable, Identifiable, Equatable {
    public enum Phase: String, Decodable, Sendable { case waiting, downloading, creating, failed }
    public let id: Int
    public let name: String
    public let platform: RigDevice.Platform
    public let model: String
    public let system: String
    public let phase: Phase
    public let doneBytes, totalBytes: Int?
    /// Why it failed, in words for the person.
    public let error: String?

    public init(
        id: Int, name: String, platform: RigDevice.Platform, model: String, system: String, phase: Phase,
        doneBytes: Int? = nil, totalBytes: Int? = nil, error: String? = nil
    ) {
        (self.id, self.name, self.platform, self.model, self.system) = (id, name, platform, model, system)
        (self.phase, self.doneBytes, self.totalBytes, self.error) = (phase, doneBytes, totalBytes, error)
    }

    /// 0 to 1, once a download is under way.
    public var downloaded: Double? {
        guard let doneBytes, let totalBytes, totalBytes > 0 else { return nil }
        return Double(doneBytes) / Double(totalBytes)
    }

    /// "Android 17" for `android-37.2`.
    public var systemName: String {
        system.firstMatch(of: /^android-(\d+)/).flatMap { Int($0.1) }.map { "Android \($0 - 20)" } ?? "iOS"
    }
}

/// `GET /v1/catalog`: what can be made on the rig.
public struct RigCatalog: Decodable, Sendable, Equatable {
    public struct Model: Decodable, Sendable, Identifiable, Equatable {
        public enum Family: String, Decodable, Sendable { case phone, foldable, tablet }
        public let id: String
        public let name: String
        public let platform: RigDevice.Platform
        public let family: Family
        public let systems: [String]
        /// While it runs, about.
        public let memBytes: Int
    }

    /// A version of Android or iOS.
    public struct System: Decodable, Sendable, Identifiable, Equatable {
        public let id: String
        public let name: String
        public let platform: RigDevice.Platform
        /// Set when the rig does not have it yet.
        public let downloadBytes: Int?
        public let diskBytes: Int
    }

    /// Newest first.
    public let models: [Model]
    public let systems: [System]
    public let freeBytes: Int
    /// Google's list did not load.
    public let isPartial: Bool?
}

/// A device to make.
public struct RigNewDevice: Encodable, Sendable, Equatable {
    public let model, system, name: String
    public init(model: String, system: String, name: String) { (self.model, self.system, self.name) = (model, system, name) }

    /// The rig's rule for a name (server/Sources/Server/Devices/Catalog.swift).
    public static func isName(_ text: String) -> Bool {
        text.utf16.count <= 40 && text.last != " "
            && text.wholeMatch(of: /[\p{L}\p{N}][\p{L}\p{M}\p{N} ._()'’\-]*/.matchingSemantics(.unicodeScalar)) != nil
    }
}

/// What goes when a device is deleted.
public struct RigBelongings: Decodable, Sendable, Equatable {
    /// Nil when the rig could not measure it.
    public let bytes: Int?
    /// Names this very device; sent back with the delete.
    public let key: String
    /// An Android version that goes too.
    public let system: String?
    /// The other Macs showing it now.
    public let openOn: [String]
}

/// `GET /v1/activity`: the rig's memory, and what its devices take of it.
public struct RigActivity: Decodable, Sendable, Equatable {
    public struct Capacity: Decodable, Sendable, Equatable {
        /// What the running devices take together.
        public let devicesBytes: Int
    }

    /// As Activity Monitor splits it: used is app, wired and compressed.
    public struct Memory: Decodable, Sendable, Equatable {
        /// How hard macOS is working to find memory, which says more than how much is used.
        public enum Pressure: String, Decodable, Sendable { case normal, warn, critical }

        public let totalBytes: Int
        public let pressure: Pressure
        public let appBytes, wiredBytes, compressedBytes, swapUsedBytes: Int
        public init(totalBytes: Int, pressure: Pressure, appBytes: Int, wiredBytes: Int, compressedBytes: Int, swapUsedBytes: Int) {
            (self.totalBytes, self.pressure, self.swapUsedBytes) = (totalBytes, pressure, swapUsedBytes)
            (self.appBytes, self.wiredBytes, self.compressedBytes) = (appBytes, wiredBytes, compressedBytes)
        }
        public var usedBytes: Int { appBytes + wiredBytes + compressedBytes }
    }

    /// Nil on a rig without macmon.
    public struct Hardware: Decodable, Sendable, Equatable {
        public struct Cluster: Decodable, Sendable, Equatable {
            public let pct: Double
            public let cores: Int
            /// `E`, `P` or `S`; an older mobilerigd does not say.
            public let label: String?
        }
        public struct GPU: Decodable, Sendable, Equatable {
            public let pct: Double
            public let mhz: Int
        }
        public struct Power: Decodable, Sendable, Equatable { public let totalW: Double }
        public struct Heat: Decodable, Sendable, Equatable { public let cpu: Double? }

        public let p, e: Cluster
        public let gpu: GPU
        public let power: Power
        public let tempC: Heat
        public let fansRpm: Int?

        public init(_ now: Macmon) {
            p = Cluster(pct: now.p.pct, cores: now.p.cores, label: now.p.label)
            e = Cluster(pct: now.e.pct, cores: now.e.cores, label: now.e.label)
            (gpu, power) = (GPU(pct: now.gpuPct, mhz: now.gpuMhz), Power(totalW: now.totalW))
            (tempC, fansRpm) = (Heat(cpu: now.cpuC.map(Double.init)), now.fansRpm)
        }

        public var cores: Int { p.cores + e.cores }
        /// Of all cores, 0 to 100.
        public var cpuPct: Double { cores == 0 ? 0 : (p.pct * Double(p.cores) + e.pct * Double(e.cores)) / Double(cores) }
    }

    public struct Workload: Decodable, Sendable, Equatable {
        public let id, name, kind: String
        public let memBytes: Int
        /// Of one core, so four busy ones are 400.
        public let cpuPct: Int?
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

    /// What a device takes, or would.
    public struct Memory: Decodable, Sendable, Equatable {
        public let avd: String
        let configuredBytes, expectedBytes: Int?

        /// The same sum as the rig's own (server/Sources/Server/Host/Host.swift): an emulator takes more than its RAM.
        public var expected: Int? { expectedBytes ?? configuredBytes.map { $0 + 1_395_864_371 } }
    }

    /// How long mobilerigd has run, not the Mac.
    public let uptimeS: Int
    /// The rig's name in System Settings; an older mobilerigd does not say.
    public let computer: String?
    public let peers: [Peer]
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
        /// An older mobilerigd does not say: Android.
        let platform: RigDevice.Platform?
        public let status: Status
        let queuedAt: Double
        let startedAt, finishedAt: Double?
        public let error: String?
        public let artifact: Artifact?
        /// The Mac that started it.
        public let by: String?

        public var target: RigDevice.Platform { platform ?? .android }
        public var isGoing: Bool { status == .queued || status == .running }
        /// By the rig's clock, as all its times are.
        public var began: Date { Date(timeIntervalSince1970: (startedAt ?? queuedAt) / 1000) }
        public var took: Duration? { finishedAt.map { .milliseconds($0 - (startedAt ?? queuedAt)) } }
    }

    /// What the rig has the source of.
    public let projects: [String]
    public let platforms: [String: [RigDevice.Platform]]?
    public let builds: [Build]
    /// It deletes the settings files sent with a project after its builds. An older mobilerigd does not, and does not say.
    public let clearsConfig: Bool?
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
    /// Where the rig can also be reached over Wi-Fi, while that is on there.
    public let wireless: String?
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
