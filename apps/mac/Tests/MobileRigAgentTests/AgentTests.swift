import Foundation
import Testing

@testable import MobileRigAgent

private let phone = "iphone-0a1b2c3d"

private final class Heard: @unchecked Sendable {
    private let lock = NSLock()
    private var all: [AgentCall] = []
    func add(_ call: AgentCall) { lock.withLock { all.append(call) } }
    var calls: [AgentCall] { lock.withLock { all } }
}

/// Connects, says one thing and is gone before the answer, as a cancelled agent is.
private func hangUp(_ path: String) {
    var address = sockaddr_un()
    address.sun_family = sa_family_t(AF_UNIX)
    withUnsafeMutableBytes(of: &address.sun_path) { $0.copyBytes(from: Array(path.utf8)) }
    let client = socket(AF_UNIX, SOCK_STREAM, 0)
    defer { close(client) }
    _ = withUnsafePointer(to: &address) {
        $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { connect(client, $0, socklen_t(MemoryLayout<sockaddr_un>.size)) }
    }
    let line = Array((#"{"jsonrpc":"2.0","id":1,"method":"ping"}"# + "\n").utf8)
    _ = line.withUnsafeBytes { write(client, $0.baseAddress, $0.count) }
}

/// Sends lines the way an agent does, through `nc`, and returns what came back.
private func talk(_ path: String, _ lines: [String]) throws -> [String] {
    let process = Process()
    let (input, output) = (Pipe(), Pipe())
    process.executableURL = URL(filePath: "/usr/bin/nc")
    process.arguments = ["-U", "-w", "2", path]
    (process.standardInput, process.standardOutput, process.standardError) = (input, output, FileHandle.nullDevice)
    // A refused connection ends `nc` while it is still being written to.
    _ = fcntl(input.fileHandleForWriting.fileDescriptor, F_SETNOSIGPIPE, 1)
    try process.run()
    try? input.fileHandleForWriting.write(contentsOf: Data(lines.map { $0 + "\n" }.joined().utf8))
    try? input.fileHandleForWriting.close()
    let data = output.fileHandleForReading.readDataToEndOfFile()
    process.waitUntilExit()
    return String(decoding: data, as: UTF8.self).split(separator: "\n").map(String.init)
}

private func call(_ id: Int, _ tool: String, _ arguments: String) -> String {
    #"{"jsonrpc":"2.0","id":\#(id),"method":"tools/call","params":{"name":"\#(tool)","arguments":\#(arguments)}}"#
}

@Suite(.timeLimit(.minutes(1)))
struct AgentTests {
    @Test func `an agent acts on a phone through a socket only this account can open`() throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: "mobilerig-a-\(UInt32.random(in: 0 ... .max))")
        defer { try? FileManager.default.removeItem(at: folder) }
        let path = folder.appending(path: "s").path
        let heard = Heard()
        let socket = try AgentSocket(path: path, server: AgentServer(version: "1") { call in
            heard.add(call)
            return .text("done")
        })
        defer { socket.close() }
        func mode(_ path: String) throws -> Int? { try FileManager.default.attributesOfItem(atPath: path)[.posixPermissions] as? Int }
        #expect(try mode(path) == 0o600 && mode(folder.path) == 0o700)

        let replies = try talk(path, [
            #"{"jsonrpc":"2.0","id":1,"method":"initialize","params":{"protocolVersion":"2025-06-18"}}"#,
            #"{"jsonrpc":"2.0","method":"notifications/initialized"}"#,
            #"{"jsonrpc":"2.0","id":2,"method":"tools/list"}"#,
            call(3, "tap", #"{"device":"\#(phone)","x":10,"y":20}"#),
            // Refused: no such tool or method, a key too many, a wrong id, a bool for a number, a path that climbs.
            call(4, "shell", "{}"),
            #"{"jsonrpc":"2.0","id":5,"method":"resources/list"}"#,
            call(6, "tap", #"{"device":"\#(phone)","x":10,"y":20,"force":1}"#),
            call(7, "screenshot", #"{"device":"-d x"}"#),
            call(8, "tap", #"{"device":"\#(phone)","x":true,"y":20}"#),
            call(9, "install_app", #"{"device":"\#(phone)","path":"/a/../b.apk"}"#),
            call(10, "list_devices", "[1]"),
            // Too long a clip, and an agent choosing where a file goes.
            call(11, "start_recording", #"{"device":"\#(phone)","seconds":61}"#),
            call(12, "screenshot", #"{"device":"\#(phone)","save":"/tmp/a.png"}"#),
        ])
        #expect(replies.count == 12)
        #expect(replies[1].contains("set_appearance") && replies[2].contains("done"))
        #expect(replies.dropFirst(3).allSatisfy { $0.contains(#""error""#) })
        #expect(heard.calls == [.tap(device: phone, at: CGPoint(x: 10, y: 20))])
        #expect(AgentCall.type(device: phone, text: "hunter2").words == "Typed 7 characters")
        // A real phone gets no logs, rotation, clip, start or stop.
        let virtualOnly: [AgentCall] = [.logs(device: phone, lines: 1, atLeast: .info), .rotate(device: phone, isLandscape: true), .start(device: phone), .stop(device: phone),
            .startRecording(device: phone, seconds: 5), .stopRecording(device: phone)]
        #expect(virtualOnly.allSatisfy { !$0.isAllowed(onVirtual: false) && $0.isAllowed(onVirtual: true) })

        // A second copy of the app does not take the socket, and callers that hang up do not end this one.
        #expect(throws: AgentSocket.Failure.self) { try AgentSocket(path: path, server: AgentServer(version: "2") { _ in .text("") }) }
        for _ in 0..<50 { hangUp(path) }
        Thread.sleep(forTimeInterval: 0.3)
        #expect(try talk(path, [#"{"jsonrpc":"2.0","id":1,"method":"ping"}"#]).count == 1)
        // What the wire and an iPhone cannot type is refused before the first key.
        #expect(!AgentCall.canType("Let’s", anyCharacter: false) && AgentCall.canType("Let’s", anyCharacter: true))

        // An endless line is cut off, and switching off removes the way in.
        #expect(try talk(path, [String(repeating: "x", count: 200_000)]).count <= 1)
        socket.close()
        #expect(!FileManager.default.fileExists(atPath: path))
        #expect(try talk(path, [#"{"jsonrpc":"2.0","id":1,"method":"ping"}"#]).isEmpty)
    }
}
