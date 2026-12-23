// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "mac-mobile-lab",
    // macOS 26 is where the glass APIs start.
    platforms: [.macOS(.v26)],
    targets: [
        // The pinned link to the rig and the stream path: socket, H.264 decoding, input. No windows in here.
        .target(name: "LabStream"),
        // The first run on both Macs: pairing, and turning a Mac into a rig. No windows in here either.
        .target(name: "LabSetup", dependencies: ["LabStream"]),
        // An Android phone over Wi-Fi, straight to this Mac: pairing, screen and input. No windows in here.
        .target(name: "LabPhone", dependencies: ["LabSetup", "LabStream"]),
        .executableTarget(
            name: "MacMobileLab",
            dependencies: ["LabPhone", "LabSetup", "LabStream"],
            swiftSettings: [.defaultIsolation(MainActor.self)]
        ),
        .testTarget(name: "LabStreamTests", dependencies: ["LabStream"]),
        .testTarget(name: "LabSetupTests", dependencies: ["LabSetup"]),
        .testTarget(name: "LabPhoneTests", dependencies: ["LabPhone"]),
    ]
)
