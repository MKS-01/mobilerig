import Foundation

/// What the app sends on `/v1/stream`. The rig checks each one against the schema in
/// server/Sources/Server/Daemon/Wire.swift and closes the socket on a bad one, so the names must match it exactly.
public enum ControlMessage: Sendable, Equatable {
    public enum Orientation: String, Sendable { case portrait, landscape }

    case ping(id: Int)
    /// One finger; x and y are fractions of the screen, 0 to 1.
    case touch(x: Double, y: Double, down: Bool)
    /// A key by its web name: "a", "Enter", "GoBack".
    case key(String)
    case rotate(Orientation)
    /// Folds a foldable. The rig refuses it for any other device.
    case posture(Posture)
    /// The device to show on this connection; nil for none.
    case select(avd: String?)
    /// A picture has arrived. Only for a rig that sent `pace`.
    case seen
    /// The next pictures can't be shown without a key frame. Only for a rig that sent `pace`.
    case refresh
    /// Whether to send the device's log. Only for a rig that sent `logs`.
    case logs(on: Bool)

    var json: String {
        let fields: [String: Any] = switch self {
        case .ping(let id): ["type": "ping", "id": id]
        case .touch(let x, let y, let down): ["type": "touch", "id": 0, "x": x, "y": y, "down": down]
        case .key(let key): ["type": "key", "key": key]
        case .rotate(let to): ["type": "rotate", "to": to.rawValue]
        case .posture(let to): ["type": "posture", "to": to.rawValue]
        case .seen: ["type": "seen"]
        case .refresh: ["type": "refresh"]
        case .logs(let on): ["type": "logs", "on": on]
        case .select(let avd): ["type": "select", "avd": avd ?? NSNull()]
        }
        // Strings, numbers and booleans always encode.
        let data = try! JSONSerialization.data(withJSONObject: fields)
        return String(decoding: data, as: UTF8.self)
    }
}

/// What the rig sends back as text. Types this app has no use for yet read as nil.
enum RigMessage: Equatable {
    /// The largest text message the wire allows (Limits.controlMessageBytes in server/Sources/Server/Daemon/Wire.swift).
    static let maxBytes = 64 * 1024

    case pong(id: Int)
    case device(avd: String?)
    case drive(allowed: Bool)
    case notice(isError: Bool, text: String)
    /// This stream is on Wi-Fi: the rig wants to hear of each picture.
    case pace
    /// It sends the device's log only when asked.
    case logs

    private struct Wire: Decodable {
        let type: String
        let id: Int?
        let avd: String?
        let allowed: Bool?
        let level: String?
        let text: String?
    }

    init?(json: String) {
        guard json.utf8.count <= Self.maxBytes,
            let m = try? JSONDecoder().decode(Wire.self, from: Data(json.utf8))
        else { return nil }
        switch m.type {
        case "pong":
            guard let id = m.id else { return nil }
            self = .pong(id: id)
        case "pace": self = .pace
        case "logs": self = .logs
        case "device": self = .device(avd: m.avd)
        case "drive":
            guard let allowed = m.allowed else { return nil }
            self = .drive(allowed: allowed)
        case "notice":
            guard let text = m.text else { return nil }
            self = .notice(isError: m.level == "error", text: text)
        default: return nil
        }
    }
}
