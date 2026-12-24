import CryptoKit
import Foundation

/// Google's terms for the Android tools. The person reads and accepts them in the app; the tools then
/// look for the SHA-1 of the text that was accepted, in a file named after it.
public struct AndroidTerms: Sendable, Equatable, Identifiable {
    public let id: String
    public let text: String

    /// The hash the Android tools expect.
    var hash: String { Insecure.SHA1.hash(data: Data(text.utf8)).map { String(format: "%02x", $0) }.joined() }

    /// The tools and the emulator, and the system image with Google Play.
    private static let sources = [
        ("android-sdk-license", "https://dl.google.com/android/repository/repository2-3.xml"),
        ("android-sdk-arm-dbt-license", "https://dl.google.com/android/repository/sys-img/google_apis_playstore/sys-img2-3.xml"),
    ]

    @concurrent
    public static func fetch() async throws -> [AndroidTerms] {
        try await withThrowingTaskGroup(of: AndroidTerms.self) { group in
            for (id, address) in sources {
                group.addTask {
                    let (data, _) = try await URLSession.shared.data(from: URL(string: address)!)
                    guard let terms = read(id, from: data) else { throw Shell.Failure("Google's terms could not be read.") }
                    return terms
                }
            }
            return try await group.reduce(into: []) { $0.append($1) }.sorted { $0.id > $1.id }
        }
    }

    static func read(_ id: String, from xml: Data) -> AndroidTerms? {
        let finder = Finder(id)
        let parser = XMLParser(data: xml)
        parser.delegate = finder
        // It stops as soon as it has the text, which counts as a failure.
        _ = parser.parse()
        return finder.text.map { AndroidTerms(id: id, text: tidy($0)) }
    }

    /// The spaces and lines as Android's own tools join them before they hash the text.
    private static func tidy(_ text: String) -> String {
        [("(?<=\\s)[ \\t]*", ""), ("(?<!\\n)\\n(?!\\n)", " "), (" +", " ")]
            .reduce(text) { $0.replacingOccurrences(of: $1.0, with: $1.1, options: .regularExpression) }
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private final class Finder: NSObject, XMLParserDelegate {
        private let id: String
        private var heard: String?
        private(set) var text: String?
        init(_ id: String) { self.id = id }

        func parser(
            _ parser: XMLParser, didStartElement name: String, namespaceURI: String?, qualifiedName: String?,
            attributes: [String: String]
        ) {
            if name == "license", attributes["id"] == id { heard = "" }
        }

        func parser(_ parser: XMLParser, foundCharacters string: String) { heard?.append(string) }

        func parser(_ parser: XMLParser, didEndElement name: String, namespaceURI: String?, qualifiedName: String?) {
            guard name == "license", let heard else { return }
            text = heard
            parser.abortParsing()
        }
    }

    // MARK: What was accepted

    private static func file(_ home: URL) -> URL { home.appending(path: ".mobilerig/android-terms.json") }

    public static func accept(_ terms: [AndroidTerms], home: URL = .homeDirectory) throws {
        let file = file(home)
        try FileManager.default.createDirectory(
            at: file.deletingLastPathComponent(), withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        try JSONEncoder().encode(Dictionary(uniqueKeysWithValues: terms.map { ($0.id, $0.hash) })).write(to: file, options: .atomic)
    }

    /// By name, only for the terms this app shows.
    static func accepted(home: URL = .homeDirectory) -> [String: String] {
        guard let data = try? Data(contentsOf: file(home)), let all = try? JSONDecoder().decode([String: String].self, from: data)
        else { return [:] }
        return all.filter { entry in sources.contains { $0.0 == entry.key } && entry.value.wholeMatch(of: /[0-9a-f]{40}/) != nil }
    }

    /// Here, or with Android's own tool on a rig that was set up before.
    public static func areAccepted(home: URL = .homeDirectory) -> Bool {
        accepted(home: home).count == sources.count
            || sources.allSatisfy { FileManager.default.fileExists(atPath: "\(RigSetup.sdk)/licenses/\($0.0)") }
    }
}
