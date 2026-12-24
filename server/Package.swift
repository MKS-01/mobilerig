// swift-tools-version: 6.0
import PackageDescription

// mmld, the rig's server. No outside packages: Apple's frameworks, macOS's libcurl and SimBridge.
let package = Package(
    name: "mmld",
    platforms: [.macOS(.v15)],
    targets: [
        // Private simulator APIs are behind this one Objective-C target.
        .target(name: "SimBridge"),
        // libcurl speaks the HTTP/2 the emulator's gRPC needs; its options are C varargs.
        .target(name: "CCurl", linkerSettings: [.linkedLibrary("curl")]),
        .target(name: "Server", dependencies: ["SimBridge", "CCurl"], swiftSettings: [.swiftLanguageMode(.v5)]),
        .executableTarget(name: "mmld", dependencies: ["Server"], swiftSettings: [.swiftLanguageMode(.v5)]),
        .testTarget(name: "ServerTests", dependencies: ["Server"], swiftSettings: [.swiftLanguageMode(.v5)]),
    ]
)
