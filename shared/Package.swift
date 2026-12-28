// swift-tools-version: 6.0
import PackageDescription

// What the rig's server and the Mac app must do the same way, written once. Only what both use, and no outside packages.
let package = Package(
    name: "shared",
    // The server's, the older of the two.
    platforms: [.macOS(.v15)],
    products: [.library(name: "MobileRigShared", targets: ["MobileRigShared"])],
    targets: [
        .target(name: "MobileRigShared"),
        .testTarget(name: "MobileRigSharedTests", dependencies: ["MobileRigShared"]),
    ]
)
