import Foundation

/// What Apple's own tool already says, so it needs no private call.
enum Devicectl {
    static let path = "/Library/Developer/PrivateFrameworks/CoreDevice.framework/Versions/A/Resources/bin/devicectl"

    static func tunnelAddress(of phone: UUID) throws -> String {
        let devices = try result(["list", "devices"])["devices"] as? [[String: Any]] ?? []
        let mine = devices.first { ($0["identifier"] as? String).flatMap(UUID.init) == phone }
        guard let address = (mine?["connectionProperties"] as? [String: Any])?["tunnelIPAddress"] as? String else {
            throw Phone.Failure(what: "There is no tunnel to the iPhone.")
        }
        return address
    }

    /// The main screen's own pixels, which the stream pads.
    static func screen(of phone: UUID) throws -> (width: Int, height: Int) {
        let displays = try result(["device", "info", "displays", "--device", phone.uuidString])["displays"] as? [[String: Any]] ?? []
        guard let size = displays.first(where: { $0["primary"] as? Bool == true })?["nativeSize"] as? [NSNumber], size.count == 2 else {
            throw Phone.Failure(what: "The iPhone did not say how large its screen is.")
        }
        return (size[0].intValue, size[1].intValue)
    }

    private static func result(_ arguments: [String]) throws -> [String: Any] {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: path)
        process.arguments = arguments + ["--quiet", "--timeout", "20", "--json-output", "-"]
        let out = Pipe()
        process.standardOutput = out
        process.standardError = FileHandle.nullDevice
        // Not the app's stdin: its commands are ours.
        process.standardInput = FileHandle.nullDevice
        try process.run()
        let data = out.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        guard let all = try? JSONSerialization.jsonObject(with: data) as? [String: Any], let result = all["result"] as? [String: Any]
        else { throw Phone.Failure(what: "devicectl could not reach the iPhone.") }
        return result
    }
}
