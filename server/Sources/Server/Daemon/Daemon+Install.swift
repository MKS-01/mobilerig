// Putting an app on a device: an upload or a build, and a build's download.

import Darwin
import Foundation

extension Daemon {
    func install(_ device: Device, _ request: Request, _ by: String?, _ body: inout Body) -> Response {
        guard let devices = o.devices else { return .failure("no device manager", status: 404) }
        // An iOS build is a folder, so it travels zipped; an APK is already a zip.
        let ios = device.platform == .ios
        guard let declared = request.length, declared > 0 else { return .failure("Content-Length is required.", status: 411) }
        guard declared <= Limits.installBytes else { return .failure("Build too large.", status: 413) }
        guard device.state == .running else { return reply(.fail("\(device.name) is not running.")) }

        try? FileManager.default.createDirectory(atPath: devices.uploads, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        let name = (0..<12).map { _ in String(format: "%02x", UInt8.random(in: 0...255)) }.joined()
        let path = "\(devices.uploads)/\(name).\(ios ? "zip" : "apk")"
        func audit(_ ok: Bool) {
            o.audit?.record("install", "\(device.avd) (\(String(format: "%.1f", Double(declared) / 1024 / 1024)) MB)", ok: ok, by: by)
        }
        // Streamed to a private file as it comes: never held whole in memory.
        let fd = open(path, O_WRONLY | O_CREAT | O_EXCL, 0o600)
        guard fd >= 0 else { return .failure("The rig could not take the upload.", status: 500) }
        defer {
            Darwin.close(fd)
            unlink(path)
        }
        var head = Data()
        while let piece = body.next() {
            if head.count < 4 { head.append(piece.prefix(4 - head.count)) }
            guard piece.withUnsafeBytes({ write(fd, $0.baseAddress, $0.count) }) == piece.count else {
                audit(false)
                return .failure("The rig could not take the upload.", status: 500)
            }
        }
        guard body.left == 0 else {
            audit(false)
            return .failure("The upload was cut short.", status: 400)
        }
        guard looksLikeZip(head) else {
            audit(false)
            return .failure(ios ? "That file is not a zipped .app." : "That file is not an APK.", status: 415)
        }
        let result = devices.manager.install(device.avd, path: path)
        audit(result.ok)
        return reply(result.ok ? .done("Installed on \(device.name).") : result)
    }

    func installBuild(_ id: Int, on avd: String, _ by: String?) -> Response {
        guard let builds = o.builds, let manager = o.devices?.manager else { return noBuilds }
        guard Name.isDevice(avd) else { return .failure("bad device name", status: 400) }
        guard let found = builds.artifact(id) else { return reply(.fail("Build #\(id) has no app."), status: 404) }
        if o.paused() { return refusePaused(by, "build.install", "#\(id) on \(avd)") }
        guard let device = manager.list().first(where: { $0.avd == avd }) else {
            return reply(.fail("No device named \(avd) on this rig."), status: 404)
        }
        let platform = found.build.platform ?? .android
        guard device.platform == platform else {
            return reply(.fail("\(device.name) is not an \(platform == .ios ? "iOS simulator" : "Android device")."))
        }
        guard device.state == .running else { return reply(.fail("\(device.name) is not running.")) }
        let result = inUse(avd) { manager.install(avd, path: found.path) }
        o.audit?.record("build.install", "\(found.build.project) #\(found.build.id) on \(avd)", ok: result.ok, by: by)
        guard result.ok else { return reply(result) }
        let words = builds.launchWords(of: found.build.project, for: platform)
        let opened = found.build.artifact?.appId.map { launch(avd, $0, words) } ?? false
        return reply(
            .done(opened ? "Installed and opened on \(device.name)." : "Installed on \(device.name). Open the app on the device."))
    }

    /// Opens an installed app, through the watched session when there is one.
    private func launch(_ avd: String, _ appId: String, _ words: [String]) -> Bool {
        if let watched = lock.withLock({ feeds[avd] }) { return watched.session.actions.launch(appId, with: words).ok }
        guard let session = try? o.devices?.manager.open(avd) else { return false }
        defer { session.close() }
        return session.actions.launch(appId, with: words).ok
    }

    /// A passed build's app, for a Mac to keep or to put on a phone of its own: an APK, or a zipped simulator `.app`.
    func sendBuild(_ id: Int, _ by: String?) -> Response {
        guard let builds = o.builds else { return noBuilds }
        guard let found = builds.artifact(id) else { return reply(.fail("Build #\(id) has no app."), status: 404) }
        o.audit?.record("build.download", "\(found.build.project) #\(found.build.id)", ok: true, by: by)
        return Response(status: 200, 
            type: found.build.platform == .ios ? "application/zip" : "application/vnd.android.package-archive", file: found.path)
    }
}
