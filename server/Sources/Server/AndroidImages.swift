// The Android versions an emulator can run: those on this rig, and those Google offers. The SDK belongs to the rig's
// owner, so what mobilerigd downloads goes into a folder of its own user, and an AVD names it by its full path.
import CryptoKit
import Foundation

/// One system image in Google's list.
struct RemoteImage: Equatable {
    /// "android-37.2"
    var id: String
    var bytes: Int
    var sha1: String
    var file: String
    var licence: String
    /// What the Android tools write down once the terms are accepted.
    var licenceHash: String
    /// The oldest emulator that runs it.
    var emulator: [Int]
}

/// "android-37.2" as [37, 2]; nil for a preview or anything else.
func androidVersion(_ id: String) -> [Int]? {
    id.wholeMatch(of: #/android-(\d{2,3})(?:\.(\d{1,2}))?/#).map { [Int($0.1)!, $0.2.flatMap { Int($0) } ?? 0] }
}

/// API 33 is Android 13, and it has gone up by one each since.
func androidName(_ id: String) -> String { androidVersion(id).map { "Android \($0[0] - 20)" } ?? id }

/// Google's sys-img2-3.xml: the released images with Google Play for Apple silicon.
func parseImages(_ xml: Data) -> [RemoteImage] {
    let reader = ImageList()
    let parser = XMLParser(data: xml)
    parser.shouldResolveExternalEntities = false
    parser.delegate = reader
    return parser.parse() ? reader.images() : []
}

private final class ImageList: NSObject, XMLParserDelegate {
    private var texts: [String: String] = [:]
    private var found: [(id: String, values: [String: String])] = []
    private var licence: String?
    private var package: (id: String, values: [String: String])?
    private var path: [String] = []
    private var text = ""

    func images() -> [RemoteImage] {
        found.compactMap { id, v in
            guard v["channel"] == "channel-0", let bytes = v["complete/size"].flatMap({ Int($0) }), (1...20_000_000_000).contains(bytes),
                let sha1 = v["complete/checksum"], matches(sha1, #/[0-9a-f]{40}/#),
                let file = v["complete/url"], matches(file, #/[A-Za-z0-9][A-Za-z0-9._\-]*\.zip/#),
                let licence = v["licence"], matches(licence, #/[a-z][a-z0-9\-]*/#), let terms = texts[licence]
            else { return nil }
            let hash = Insecure.SHA1.hash(data: Data(Self.tidy(terms).utf8)).map { String(format: "%02x", $0) }.joined()
            return RemoteImage(
                id: id, bytes: bytes, sha1: sha1, file: file, licence: licence, licenceHash: hash,
                emulator: ["major", "minor", "micro"].map { v["min-revision/\($0)"].flatMap { Int($0) } ?? 0 })
        }
    }

    /// The spaces and lines as Android's own tools join them before they hash the text (AndroidTerms.swift in the app too).
    private static func tidy(_ text: String) -> String {
        [("(?<=\\s)[ \\t]*", ""), ("(?<!\\n)\\n(?!\\n)", " "), (" +", " ")]
            .reduce(text) { $0.replacingOccurrences(of: $1.0, with: $1.1, options: .regularExpression) }
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    func parser(
        _: XMLParser, didStartElement name: String, namespaceURI _: String?, qualifiedName _: String?, attributes: [String: String]
    ) {
        path.append(name)
        text = ""
        switch name {
        case "license": licence = attributes["id"]
        case "remotePackage":
            let parts = (attributes["path"] ?? "").split(separator: ";").map(String.init)
            if parts.count == 4, parts[0] == "system-images", androidVersion(parts[1]) != nil,
                parts[2...] == ["google_apis_playstore", "arm64-v8a"]
            {
                package = (parts[1], [:])
            }
        case "uses-license": package?.values["licence"] = attributes["ref"]
        case "channelRef": package?.values["channel"] = attributes["ref"]
        default: break
        }
    }

    func parser(_: XMLParser, foundCharacters string: String) { text += string }

    func parser(_: XMLParser, didEndElement name: String, namespaceURI _: String?, qualifiedName _: String?) {
        if name == "license", let licence { texts[licence] = text }
        if name == "remotePackage", let done = package {
            found.append(done)
            package = nil
        }
        // Each value under its parent's name: a patch has a size and a url too.
        package?.values[path.suffix(2).joined(separator: "/")] = text.trimmingCharacters(in: .whitespacesAndNewlines)
        path.removeLast()
        text = ""
    }
}

/// Fetches `url` into a file, saying how many bytes are there as it goes. Nil when it is done, else why not.
typealias Fetch = @Sendable (_ url: String, _ file: String, _ limit: Int, _ making: Making?) -> String?

/// curl, over HTTPS only and never past `limit`.
@Sendable func curl(_ url: String, _ file: String, _ limit: Int, _ making: Making?) -> String? {
    let command = [
        "/usr/bin/curl", "-fsS", "--proto", "=https", "--proto-redir", "=https", "-L", "--max-redirs", "3", "--connect-timeout", "10",
        // Stuck for half a minute is over. The list itself is small, and a person waits for it.
        "--speed-limit", "1000", "--speed-time", "30", "--max-time", making == nil ? "15" : "14400",
        "--max-filesize", String(limit), "-o", file, url,
    ]
    guard let child = try? Child(command) else { return "curl did not start." }
    var stopped: String?
    while child.wait(0.5) == nil {
        let bytes = (try? FileManager.default.attributesOfItem(atPath: file)[.size] as? NSNumber)?.intValue ?? 0
        making?.downloaded(bytes, of: limit)
        if making?.isCanceled == true { stopped = "Canceled." } else if bytes > limit { stopped = "It is larger than Google said." }
        if stopped != nil { child.signalGroup(SIGKILL) }
    }
    return stopped ?? (child.exitCode == 0 ? nil : "The rig could not reach Google, or the connection broke off.")
}

final class AndroidImages: @unchecked Sendable {
    static let source = "https://dl.google.com/android/repository/sys-img/google_apis_playstore/"
    /// Older ones are offered only when they are here.
    private static let oldest = 33

    private let sdk: String
    let folder: String
    private let fetch: Fetch
    private let offered: Shared<[RemoteImage]>

    init(sdk: String, folder: String, fetch: @escaping Fetch = curl) {
        (self.sdk, self.folder, self.fetch) = (sdk, folder, fetch)
        offered = Shared(age: 6 * 3600) {
            let file = NSTemporaryDirectory() + "mobilerig-images-\(UUID().uuidString).xml"
            defer { unlink(file) }
            guard fetch(Self.source + "sys-img2-3.xml", file, 16 * 1024 * 1024, nil) == nil,
                let xml = FileManager.default.contents(atPath: file)
            else { return nil }
            let images = parseImages(xml)
            return images.isEmpty ? nil : images
        }
    }

    /// Each image on this rig and its folder, the owner's SDK first.
    private var here: [(id: String, path: String)] {
        func look(_ root: String, _ inside: String) -> [(String, String)] {
            ((try? FileManager.default.contentsOfDirectory(atPath: root)) ?? []).filter { androidVersion($0) != nil }
                .map { ($0, "\(root)/\($0)/\(inside)") }
                .filter { FileManager.default.fileExists(atPath: "\($0.1)/system.img") }
        }
        return look("\(sdk)/system-images", "google_apis_playstore/arm64-v8a") + look(folder, "arm64-v8a")
    }

    /// Held over a download, so two of the same can't meet; other changes to devices go on meanwhile.
    var lock: ChangeLock { ChangeLock(path: "\(folder).lock") }

    /// A version in the owner's SDK, for avdmanager to start from.
    var base: String? { here.first { $0.path.hasPrefix(sdk) }?.id }

    func path(of id: String) -> String? { here.first { $0.id == id }?.path }

    /// One for each Android version: the newest that is here, else the newest Google has. Newest first.
    func systems() -> (systems: [System], isPartial: Bool) {
        let remote = offered.get()
        let emulator = ((try? String(contentsOfFile: "\(sdk)/emulator/source.properties", encoding: .utf8)) ?? "")
            .firstMatch(of: #/Pkg\.Revision=(\d+)\.(\d+)\.(\d+)/#).map { [Int($0.1)!, Int($0.2)!, Int($0.3)!] } ?? [0, 0, 0]
        var best: [Int: (id: String, bytes: Int?)] = [:]
        func consider(_ id: String, _ bytes: Int?) {
            guard let version = androidVersion(id) else { return }
            if let now = best[version[0]] {
                guard (now.bytes == nil) == (bytes == nil), androidVersion(now.id)!.lexicographicallyPrecedes(version) else { return }
            }
            best[version[0]] = (id, bytes)
        }
        for image in here { consider(image.id, nil) }
        for image in remote ?? [] where androidVersion(image.id)![0] >= Self.oldest && !emulator.lexicographicallyPrecedes(image.emulator) {
            consider(image.id, image.bytes)
        }
        let systems = best.sorted { $0.key > $1.key }.map { _, image in
            System(
                id: image.id, name: androidName(image.id), platform: .android, downloadBytes: image.bytes,
                // An image unpacks to about twice its download.
                diskBytes: 5_000_000_000 + 2 * (image.bytes ?? 0))
        }
        return (systems, remote == nil)
    }

    /// Downloads and unpacks an image beside the others. Nil when it is in place, else why not.
    func bring(_ id: String, _ making: Making) -> String? {
        if path(of: id) != nil { return nil }
        let name = androidName(id)
        guard let image = offered.get()?.first(where: { $0.id == id }) else { return "\(name) is not on Google's list now." }
        // Nobody accepts terms here: that is the person's to do, in the app at the rig.
        let accepted = (try? String(contentsOfFile: "\(sdk)/licenses/\(image.licence)", encoding: .utf8)) ?? ""
        guard accepted.split(whereSeparator: \.isWhitespace).contains(Substring(image.licenceHash)) else {
            return "Google's terms for \(name) are not accepted on this rig, or have changed since."
                + (Place.isThisMac ? " Accept them in Android Studio's SDK Manager." : "")
        }
        let files = FileManager.default
        try? files.createDirectory(atPath: folder, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        let work = "\(folder)/.new-\(id)"
        // Left by a server that was stopped halfway.
        try? files.removeItem(atPath: work)
        // The zip, what is in it, and the first boot.
        let needed = image.bytes * 4 + 4_000_000_000, free = freeDisk(folder)
        guard free >= needed else {
            return "\(name) needs \(gigabytes(needed)) of free space while it is put in place, and the rig has \(gigabytes(free))."
        }
        defer {
            try? files.removeItem(atPath: work)
            making.downloaded(nil, of: nil)
        }
        guard (try? files.createDirectory(atPath: work, withIntermediateDirectories: true)) != nil else { return "The rig could not make a folder for \(name)." }
        let zip = "\(work)/image.zip"
        making.downloaded(0, of: image.bytes)
        if let why = fetch(Self.source + image.file, zip, image.bytes, making) { return "\(name) did not download. \(why)" }
        making.downloaded(nil, of: nil)
        guard sha1(zip) == image.sha1 else { return "\(name) arrived damaged and was thrown away. Try again." }
        // bsdtar refuses "..", absolute paths and writing through links unless told otherwise.
        guard Child.run(["/usr/bin/bsdtar", "-xf", zip, "-C", work], timeout: 900).ok,
            files.fileExists(atPath: "\(work)/arm64-v8a/system.img")
        else { return "\(name) could not be unpacked." }
        unlink(zip)
        if making.isCanceled { return "Canceled." }
        guard rename(work, "\(folder)/\(id)") == 0 else { return "\(name) could not be put in place." }
        return nil
    }

    private func sha1(_ path: String) -> String? {
        guard let file = FileHandle(forReadingAtPath: path) else { return nil }
        defer { try? file.close() }
        var hash = Insecure.SHA1()
        while let piece = autoreleasepool(invoking: { try? file.read(upToCount: 4 * 1024 * 1024) }), !piece.isEmpty { hash.update(data: piece) }
        return hash.finalize().map { String(format: "%02x", $0) }.joined()
    }

    /// The image an AVD's config names, when it is one mobilerigd brought.
    func brought(_ config: String) -> String? {
        guard let id = config.firstMatch(of: #/(?m)^image\.sysdir\.1[ \t]*=[ \t]*(\S+)$/#).map({ String($0.1) }),
            id.hasPrefix(folder + "/"), let name = id.dropFirst(folder.count + 1).split(separator: "/").first.map(String.init),
            androidVersion(name) != nil
        else { return nil }
        return name
    }

    /// What a server that was stopped halfway through a download left.
    func tidy() {
        lock.holdIfFree {
            for name in (try? FileManager.default.contentsOfDirectory(atPath: folder)) ?? [] where name.hasPrefix(".new-android-") {
                try? FileManager.default.removeItem(atPath: "\(folder)/\(name)")
            }
        }
    }

    /// Deletes what was downloaded for devices that are gone.
    func dropUnused(_ isUsed: (String) -> Bool) {
        for id in (try? FileManager.default.contentsOfDirectory(atPath: folder)) ?? [] where androidVersion(id) != nil && !isUsed(id) {
            try? FileManager.default.removeItem(atPath: "\(folder)/\(id)")
        }
    }
}
