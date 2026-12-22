import Foundation

/// How a foldable is held, by the wire's names.
public enum Posture: String, Decodable, Sendable { case closed, half, open }

/// One entry of `GET /v1/devices`, only the parts the app shows. The names are the wire's.
public struct RigDevice: Decodable, Sendable, Identifiable, Equatable {
    public enum Platform: String, Decodable, Sendable { case android, ios }
    public enum State: String, Decodable, Sendable { case off, booting, running, stopping }
    public enum Kind: String, Decodable, Sendable { case emulator, usb, simulator }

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
    /// A real phone on the rig's USB: it is plugged in or not, never started.
    public var isPhone: Bool { kind == .usb }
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
    }

    public struct Workload: Decodable, Sendable, Equatable {
        public let id: String
        public let memBytes: Int
    }

    public let capacity: Capacity?
    public let workloads: [Workload]
}

/// The rig's answer to starting or stopping a device.
public struct ActionReply: Decodable, Sendable, Equatable {
    public let ok: Bool
    public let text: String
    /// The rig wants the person's yes first; ask, then send it again confirmed.
    public let confirm: Bool?
}
