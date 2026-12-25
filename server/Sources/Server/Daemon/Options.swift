// What the daemon is started with.

import Darwin
import Foundation

public struct DaemonOptions {
    public struct Devices {
        public var manager: any DeviceManager
        /// A private folder (0700) for uploads while they install.
        public var uploads: String
        public init(manager: any DeviceManager, uploads: String) { (self.manager, self.uploads) = (manager, uploads) }
    }

    /// Concrete Thunderbolt or loopback addresses to listen on; never a wildcard.
    public var bind: [String]
    public var port: Int
    /// Starts without an address that is not there yet, and listens once it is.
    public var waitsForCable = false
    /// The app's own server for the devices of the Mac it runs on: loopback only, whatever else is asked.
    public var isLocal = false
    public var trust: Trust
    /// Names of the pinned peers, by index: also the names a Mac may sign its requests with.
    public var peerNames: [String]
    /// Callsign shown to the Mac, e.g. rig-alpha. Never the hostname.
    public var rig: String
    public var version: String
    public var maxMacs = defaultMaxMacs
    /// The rig's devices; without them there is nothing to show.
    public var devices: Devices?
    public var builds: BuildQueue?
    public var audit: AuditLog?
    /// Shuts down devices nothing is done on. Asked each time; 0 leaves them running.
    public var idleMinutes: () -> Int = { 0 }
    public var now: () -> Date = { Date() }
    /// Set at the rig: while true nothing runs and nothing new is taken.
    public var paused: () -> Bool = { false }
    /// Set at the rig: while true it also listens on its Wi-Fi address.
    public var wireless: () -> Bool = { false }
    public var wirelessAddress: () -> String? = { nil }
    public var wirelessName: () -> String? = { nil }
    /// Where the rig's own screen reads who is connected and whether a build runs.
    public var stateFile: String?
    /// Where the paired Macs' own names are kept, for the two Macs' screens.
    public var namesFile: String?
    /// This Mac's name in System Settings, for /v1/rig. Never written to a log.
    public var computer: String?
    /// What the stream shows, for /v1/rig.
    public var source = "none"
    public var hostMemory: () -> HostMemory? = readHostMemory
    /// CPU, GPU and power for the Activity page. Without it that part is left out.
    public var sampler: (any Sampler)?

    public init(bind: [String], port: Int, trust: Trust, peerNames: [String], rig: String, version: String) {
        (self.bind, self.port, self.trust) = (bind, port, trust)
        (self.peerNames, self.rig, self.version) = (peerNames, rig, version)
    }
}
