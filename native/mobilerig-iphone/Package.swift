// swift-tools-version: 6.0
import Foundation
import PackageDescription

// CoreDevice is Xcode's, linked by path, with our own interfaces for it: see Interfaces/.
let frameworks = "/Library/Developer/PrivateFrameworks"
// Only Xcode 27's CoreDevice (642 on) has the stream calls; an older Xcode builds everything else.
let info = NSDictionary(contentsOfFile: frameworks + "/CoreDevice.framework/Versions/A/Resources/Info.plist")
let coreDevice = (info?["CFBundleVersion"] as? String).flatMap { Int($0.prefix { $0 != "." }) } ?? 0

let package = Package(
    name: "mobilerig-iphone",
    platforms: [.macOS(.v14)],
    targets: [
        // A real iPhone's screen stream as bytes: no private API, so it can be tested.
        .target(name: "PhoneWire", swiftSettings: [.swiftLanguageMode(.v5)]),
        // macOS's own negotiator writes the offer (AVConference, private, loaded when it runs).
        .target(name: "Negotiator"),
        .testTarget(
            name: "PhoneWireTests", dependencies: ["PhoneWire", "Negotiator"], swiftSettings: [.swiftLanguageMode(.v5)]),
    ]
)

if coreDevice >= 642 {
    package.targets.append(
        // Runs on your Mac only: the rig's server never links CoreDevice.
        .executableTarget(
            name: "mobilerig-iphone",
            dependencies: ["PhoneWire", "Negotiator"],
            swiftSettings: [
                .swiftLanguageMode(.v5),
                .unsafeFlags(["-I", Context.packageDirectory + "/Interfaces"]),
            ],
            linkerSettings: [.unsafeFlags([
                "-F", frameworks, "-framework", "CoreDevice", "-framework", "CoreDeviceUtilities",
                "-Xlinker", "-rpath", "-Xlinker", frameworks,
            ])]
        ))
}
