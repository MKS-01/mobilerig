// swift-tools-version: 6.2
import PackageDescription

// What the rig's server does the same way: keys, a phone's messages, its log and Google's terms.
let shared = Target.Dependency.product(name: "MobileRigShared", package: "shared")

let package = Package(
    name: "MobileRig",
    // macOS 26 is where the glass APIs start.
    platforms: [.macOS(.v26)],
    products: [
        .executable(name: "MobileRig", targets: ["MobileRig"]),
        // Loaded by Google's droidsim, not by the app.
        .library(name: "DroidScreen", type: .dynamic, targets: ["DroidScreen"]),
    ],
    dependencies: [.package(path: "../../shared")],
    targets: [
        .target(name: "DroidScreen"),
        // The pinned link to the rig and the stream path: socket, H.264 decoding, input. No windows in here.
        .target(name: "MobileRigStream", dependencies: [shared]),
        // Running the system's own tools on this Mac. The rig's shell and root are not in here: they are in MobileRigSetup.
        .target(name: "MobileRigShell"),
        // The first run on both Macs: pairing, and turning a Mac into a rig. No windows in here either.
        .target(name: "MobileRigSetup", dependencies: ["MobileRigShell", "MobileRigStream", shared]),
        // An Android phone over Wi-Fi, straight to this Mac: pairing, screen and input. No windows in here.
        .target(name: "MobileRigPhone", dependencies: ["MobileRigShell", "MobileRigStream", shared]),
        // The way in for an AI agent: its protocol, its checks and its socket. No phones in here.
        .target(name: "MobileRigAgent"),
        // Who holds which port, what builds leave on disk, and droidsim with its screen. No windows in here.
        .target(name: "MobileRigTools", dependencies: ["MobileRigShell", "MobileRigStream", shared]),
        .executableTarget(
            name: "MobileRig",
            dependencies: ["MobileRigAgent", "MobileRigPhone", "MobileRigSetup", "MobileRigShell", "MobileRigStream", "MobileRigTools", shared],
            swiftSettings: [.defaultIsolation(MainActor.self)]
        ),
        .testTarget(name: "MobileRigAgentTests", dependencies: ["MobileRigAgent"]),
        .testTarget(name: "MobileRigStreamTests", dependencies: ["MobileRigStream"]),
        .testTarget(name: "MobileRigSetupTests", dependencies: ["MobileRigSetup", "MobileRigShell", shared]),
        .testTarget(name: "MobileRigPhoneTests", dependencies: ["MobileRigPhone", shared]),
        .testTarget(name: "MobileRigToolsTests", dependencies: ["MobileRigShell", "MobileRigTools"]),
    ]
)
