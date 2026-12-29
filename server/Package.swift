// swift-tools-version: 6.0
import PackageDescription

// mobilerigd, the rig's server. No outside packages: Apple's frameworks, macOS's libcurl, SimBridge and ../shared.
let package = Package(
    name: "mobilerigd",
    platforms: [.macOS(.v15)],
    dependencies: [.package(path: "../shared")],
    targets: [
        // Private simulator APIs are behind this one Objective-C target.
        .target(name: "SimBridge"),
        // libcurl speaks the HTTP/2 the emulator's gRPC needs; its options are C varargs.
        .target(name: "CCurl", linkerSettings: [.linkedLibrary("curl")]),
        .target(
            name: "Server", dependencies: ["SimBridge", "CCurl", .product(name: "MobileRigShared", package: "shared")],
            swiftSettings: [.swiftLanguageMode(.v5)]),
        .executableTarget(name: "mobilerigd", dependencies: ["Server", .product(name: "MobileRigShared", package: "shared")], swiftSettings: [.swiftLanguageMode(.v5)]),
        .testTarget(
            name: "ServerTests", dependencies: ["Server", .product(name: "MobileRigShared", package: "shared")],
            swiftSettings: [.swiftLanguageMode(.v5)]),
    ]
)
