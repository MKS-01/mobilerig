import Foundation

/// What build this is, as build-app.sh stamped it. Nil when run without the .app.
enum AppVersion {
    /// For the person: "0.1.0, build 98 (abc1234)".
    static var shown: String {
        guard let number = value("CFBundleShortVersionString"), let build = value("CFBundleVersion"), let commit = value("MMLCommit")
        else { return "Development build" }
        return "\(number), build \(build) (\(commit))"
    }
    /// What a rig with this app's server reports.
    static var server: String? { value("MMLServer") }

    private static func value(_ key: String) -> String? { Bundle.main.object(forInfoDictionaryKey: key) as? String }
}
