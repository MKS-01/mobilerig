// Fetching the Gradle a project pins before its `gradlew` does. That one tries a single address of the download host
// and fails the build when it doesn't answer; curl tries them all and goes on where it stopped.
import CryptoKit
import Foundation

struct GradleWrapper {
    let url: String
    /// Where `gradlew` looks for the zip, and then downloads nothing. It unpacks it, and checks its sum when the project has one.
    let zip: String

    /// Nil when there is nothing to fetch: no wrapper, one that keeps Gradle elsewhere, or a Gradle that is there.
    init?(in folder: String, home: String) {
        guard let text = try? String(contentsOfFile: "\(folder)/gradle/wrapper/gradle-wrapper.properties", encoding: .utf8) else { return nil }
        var values: [String: String] = [:]
        for line in text.split(whereSeparator: \.isNewline) where !line.hasPrefix("#") {
            let parts = line.split(separator: "=", maxSplits: 1).map { $0.trimmingCharacters(in: .whitespaces) }
            if parts.count == 2 { values[parts[0]] = parts[1].replacingOccurrences(of: "\\", with: "") }
        }
        for key in ["distributionBase", "zipStoreBase"] where values[key, default: "GRADLE_USER_HOME"] != "GRADLE_USER_HOME" { return nil }
        for key in ["distributionPath", "zipStorePath"] where values[key, default: "wrapper/dists"] != "wrapper/dists" { return nil }
        // Only plain characters: the address goes into a shell command.
        guard let url = values["distributionUrl"], url.wholeMatch(of: #/https://[A-Za-z0-9.\-]+(:[0-9]+)?/[A-Za-z0-9._/+\-]+\.zip/#) != nil,
            let file = url.split(separator: "/").last.map(String.init), !file.hasPrefix(".")
        else { return nil }
        let store = "\(home)/.gradle/wrapper/dists/\(file.dropLast(4))/\(Self.folder(for: url))"
        (self.url, zip) = (url, "\(store)/\(file)")
        let there = [zip, "\(zip).ok"].contains { FileManager.default.fileExists(atPath: $0) }
        if there { return nil }
    }

    /// Never left half done under the zip's own name.
    var command: String {
        let part = "\(zip).fetch"
        return "mkdir -p '\((zip as NSString).deletingLastPathComponent)' && "
            + "/usr/bin/curl -fsSL --proto '=https' --connect-timeout 20 --speed-limit 1000 --speed-time 60 --retry 5 --retry-all-errors -C - -o '\(part)' '\(url)' && "
            + "mv '\(part)' '\(zip)' || { rm -f '\(part)'; exit 1; }"
    }

    /// What Gradle is downloading, which it prints nothing about: the size so far of the files it wrote to in the last minute.
    /// Older ones are what a stopped build left.
    static func downloading(home: String, now: Date = Date()) -> Int {
        let folder = "\(home)/.gradle/.tmp"
        return ((try? FileManager.default.contentsOfDirectory(atPath: folder)) ?? [])
            .filter { $0.hasPrefix("gradle_download") }
            .compactMap { try? FileManager.default.attributesOfItem(atPath: "\(folder)/\($0)") }
            .filter { ($0[.modificationDate] as? Date).map { now.timeIntervalSince($0) < 60 } ?? false }
            .reduce(0) { $0 + ($1[.size] as? Int ?? 0) }
    }

    /// The wrapper's own name for an address: its MD5 as a number in base 36.
    static func folder(for url: String) -> String {
        var bytes = Array(Insecure.MD5.hash(data: Data(url.utf8))), digits = ""
        while bytes.contains(where: { $0 != 0 }) {
            var rest = 0
            for i in bytes.indices {
                let now = rest * 256 + Int(bytes[i])
                (bytes[i], rest) = (UInt8(now / 36), now % 36)
            }
            digits = String(rest, radix: 36) + digits
        }
        return digits
    }
}
