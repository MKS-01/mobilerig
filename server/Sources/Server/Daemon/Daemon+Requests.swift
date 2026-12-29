// HTTP: reading a request, the routes and the checks every route shares.

import Darwin
import Foundation

extension Daemon {
    // MARK: Requests

    func serve(_ connection: Connection) {
        // A pool for each request: a kept-alive connection's thread never ends to drain one.
        while autoreleasepool(invoking: { serveOne(connection) }) {}
    }

    /// False when the connection is done with.
    private func serveOne(_ connection: Connection) -> Bool {
        guard let request = Request.read(from: connection) else { return false }
        /// The peer's callsign, when it is one of the pinned ones. A label from a peer that already
        /// passed mutual TLS, not a second proof of who it is.
        let by = request.headers["x-mobilerig-from"].flatMap { o.peerNames.contains($0) ? $0 : nil }
        if request.path == ["v1", "stream"] {
            guard let socket = WebSocket.accept(request, on: connection) else {
                expectSocket(connection)
                return false
            }
            let viewer = join(socket, by: by, isWireless: connection.isWireless, asksForLogs: request.query["logs"] == "0")
            socket.read(limit: Limits.controlMessageBytes) { data, isText in receive(data, from: viewer, isText: isText) }
            leave(viewer)
            return false
        }
        if request.path.starts(with: ["v1", "tunnel"]), request.path.count <= 3 {
            if request.path.count == 2 {
                openTunnel(request, by: by, on: connection)
            } else {
                pickUpTunnel(request.path[2], from: tunnels, request, on: connection)
            }
            return false
        }
        if request.path.starts(with: ["v1", "git"]), request.path.count <= 3 {
            if request.path.count == 2 {
                offerGit(request, by: by, on: connection)
            } else {
                pickUpTunnel(request.path[2], from: o.builds?.git?.links ?? tunnels, request, on: connection)
            }
            return false
        }
        if request.headers["expect"]?.lowercased() == "100-continue" {
            connection.write(Data("HTTP/1.1 100 Continue\r\n\r\n".utf8))
        }
        var body = Body(connection: connection, left: request.length ?? 0)
        let response = respond(to: request, by: by, body: &body)
        // Unread bytes would be taken for the next request, and a client still sending may never
        // see the answer.
        let keep = body.drain() && request.headers["connection"]?.lowercased() != "close"
        return response.send(on: connection, keep: keep)
    }

    /// What is left of a request's body.
    struct Body {
        let connection: Connection
        var left: Int

        mutating func next() -> Data? {
            guard left > 0, let piece = connection.readSome(min(left, 256 * 1024), timeout: 30) else { return nil }
            left -= piece.count
            return piece
        }

        mutating func all(limit: Int) -> Data? {
            guard left <= limit else { return nil }
            var out = Data()
            while left > 0 {
                guard let piece = next() else { return nil }
                out.append(piece)
            }
            return out
        }

        /// False when the connection can't carry another request.
        mutating func drain() -> Bool {
            guard left <= Limits.installBytes else { return false }
            while left > 0 {
                if next() == nil { return false }
            }
            return true
        }
    }

    private func noteName(_ request: Request, _ by: String?) {
        guard let by, let said = request.headers["x-mobilerig-computer"]?.removingPercentEncoding else { return }
        let name = String(
            String(String.UnicodeScalarView(said.unicodeScalars.filter {
                ![.control, .format, .surrogate, .privateUse, .unassigned].contains($0.properties.generalCategory)
            })).trimmingCharacters(in: .whitespaces).prefix(64))
        lock.withLock {
            guard !name.isEmpty, macNames[by] != name else { return }
            macNames[by] = name
            if let file = o.namesFile, !writePrivate(json(macNames), to: file) {
                FileHandle.standardError.write(Data("mobilerigd: could not keep the Macs' names\n".utf8))
            }
        }
    }

    private func hear(_ by: String?) {
        if let by { lock.withLock { heard[by] = o.now() } }
    }

    func reply(_ result: ActionResult, confirm: Bool = false, status: Int? = nil) -> Response {
        .json(
            ActionReply(ok: result.ok, text: result.text.cut(to: 500), confirm: confirm ? true : nil),
            status: status ?? (result.ok ? 200 : 409))
    }

    var noBuilds: Response { .failure("This rig does not build.", status: 404) }

    /// A refusal because the rig is paused, written down like any other.
    func refusePaused(_ by: String?, _ action: String, _ target: String) -> Response {
        o.audit?.record(action, "\(target) (refused: paused)", ok: false, by: by)
        return reply(.fail(pausedText))
    }

    private func respond(to request: Request, by: String?, body: inout Body) -> Response {
        let path = request.path
        guard path.first == "v1", path.count >= 2 else { return .notFound }
        switch (request.method, path[1], path.count) {
        case ("GET", "hello", 2):
            return .json(Hello(version: o.version, rig: o.rig, wireless: lock.withLock { radio } != nil ? o.wirelessName() : nil))
        case ("GET", "rig", 2):
            noteName(request, by)
            hear(by)
            return .json(rigStatus())
        case ("GET", "activity", 2):
            hear(by)
            return .json(activity(withHardware: request.query["hardware"] != "0"))
        case ("GET", "devices", 2):
            hear(by)
            return .json(deviceList())
        case ("GET", "catalog", 2):
            guard let manager = o.devices?.manager else { return noDevices }
            return .json(manager.catalog())
        case ("POST", "devices", 2):
            return addDevice(request, by, &body)
        case ("POST", "adding", 4) where path[3] == "cancel":
            return additions.remove(buildID(path[2])) ? reply(.done("Canceled.")) : .failure("Nothing like that is being added.", status: 404)
        case ("GET", "devices", 4) where path[3] == "belongings":
            return belongings(path[2], by)
        case ("POST", "devices", 4) where path[3] == "delete":
            return deleteDevice(path[2], request, by, &body)
        case ("POST", "devices", 4):
            return deviceAction(path[2], path[3], request, by, &body)
        case ("GET", "builds", 2):
            return o.builds.map { .json($0.list()) } ?? noBuilds
        case ("POST", "builds", 2):
            guard let builds = o.builds else { return noBuilds }
            return smallRequest(request, &body, "bad build request", BuildRequest.init(request:)) { asked in
                if o.paused() { return refusePaused(by, "build.start", asked.project) }
                let r = builds.start(asked.project, for: asked.platform, by: by)
                return .json(r, status: r.ok ? 200 : 409)
            }
        case ("POST", "builds", 3) where path[2] == "clear":
            return projectRequest(request, &body) { project, builds in
                let r = builds.clear(project, by: by)
                return .json(ActionReply(ok: r.ok, text: r.text), status: r.ok ? 200 : 409)
            }
        case ("POST", "projects", 3) where path[2] == "remove":
            return projectRequest(request, &body) { project, builds in
                if o.paused() { return refusePaused(by, "project.remove", project) }
                let r = builds.removeProject(project, by: by)
                return .json(ActionReply(ok: r.ok, text: r.text), status: r.ok ? 200 : 409)
            }
        case ("GET", "builds", 4) where path[3] == "log":
            let from = request.query["from"].flatMap { Int($0) } ?? 0
            guard let log = o.builds?.log(buildID(path[2]), from: from) else { return .failure("No such build.", status: 404) }
            return .json(log)
        case ("POST", "builds", 4) where path[3] == "cancel":
            guard let builds = o.builds else { return noBuilds }
            var r = builds.cancel(buildID(path[2]), by: by)
            if !r.ok { r.id = nil }
            return .json(r, status: r.ok ? 200 : 409)
        case ("POST", "builds", 5) where path[3] == "install":
            return installBuild(buildID(path[2]), on: path[4], by)
        case ("GET", "builds", 4) where path[3] == "artifact":
            return sendBuild(buildID(path[2]), by)
        default:
            return .notFound
        }
    }

    private func buildID(_ text: String) -> Int { matches(text, #/[1-9][0-9]{0,8}/#) ? Int(text)! : 0 }

    /// The body of a build request and of a clear: a project's name and nothing else.
    private func projectRequest(_ request: Request, _ body: inout Body, _ then: (String, BuildQueue) -> Response) -> Response {
        guard let builds = o.builds else { return noBuilds }
        return smallRequest(request, &body, "bad build request", projectName) { then($0, builds) }
    }

    /// A small JSON body of a stated size, read whole and checked by `parse` before anything acts on it.
    func smallRequest<T>(
        _ request: Request, _ body: inout Body, _ refusal: String, _ parse: (Data) -> T?, _ then: (T) -> Response
    ) -> Response {
        guard let length = request.length else { return .failure("Content-Length is required.", status: 411) }
        guard length <= Limits.requestBodyBytes else { return .failure("Request too large.", status: 413) }
        guard let data = body.all(limit: Limits.requestBodyBytes), let parsed = parse(data) else { return .failure(refusal, status: 400) }
        return then(parsed)
    }
}
