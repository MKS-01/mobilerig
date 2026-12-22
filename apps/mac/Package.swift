// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "mac-mobile-lab",
    // macOS 26 is where the glass APIs start.
    platforms: [.macOS(.v26)],
    targets: [
        // The pinned link to the rig and the stream path: socket, H.264 decoding, input. No windows in here.
        .target(name: "LabStream"),
        .executableTarget(
            name: "MacMobileLab",
            dependencies: ["LabStream"],
            swiftSettings: [.defaultIsolation(MainActor.self)]
        ),
        .testTarget(name: "LabStreamTests", dependencies: ["LabStream"]),
    ]
)
