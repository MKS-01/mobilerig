import Foundation

/// What build this is, as build-app.sh stamped it. Nil when run without the .app.
enum AppVersion {
    /// For the person: "1.0.0, build 98 (abc1234)".
    static var shown: String {
        guard let number = value("CFBundleShortVersionString"), let build = value("CFBundleVersion"), let commit = value("MobileRigCommit")
        else { return "Development build" }
        return "\(number), build \(build) (\(commit))"
    }
    /// Where there is little room: "Version 1.0.0".
    static var short: String { value("CFBundleShortVersionString").map { "Version \($0)" } ?? "Development build" }
    /// What a rig with this app's server reports.
    static var server: String? { value("MobileRigServer") }

    private static func value(_ key: String) -> String? { Bundle.main.object(forInfoDictionaryKey: key) as? String }
}
