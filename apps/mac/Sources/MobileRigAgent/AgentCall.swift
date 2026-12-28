import CoreGraphics
import Foundation

/// One thing an agent asks of a device, made only from arguments that passed every check.
public enum AgentCall: Equatable, Sendable {
    public enum Button: String, Sendable, CaseIterable { case home, recents, back, enter, backspace }
    public enum Level: String, Sendable, CaseIterable { case verbose, debug, info, warning, error, fatal }

    case list
    case screenshot(device: String, isSaved: Bool)
    case startRecording(device: String, seconds: Int)
    case stopRecording(device: String)
    case tap(device: String, at: CGPoint)
    case swipe(device: String, from: CGPoint, to: CGPoint, ms: Int)
    case type(device: String, text: String)
    case press(device: String, Button)
    case appearance(device: String, isDark: Bool)
    case launch(device: String, app: String)
    case install(device: String, path: String)
    case rotate(device: String, isLandscape: Bool)
    case logs(device: String, lines: Int, atLeast: Level)
    case start(device: String)
    case stop(device: String)

    public var device: String? {
        switch self {
        case .list: nil
        case .screenshot(let id, _), .startRecording(let id, _), .stopRecording(let id), .tap(let id, _), .swipe(let id, _, _, _), .type(let id, _), .press(let id, _),
            .appearance(let id, _), .launch(let id, _), .install(let id, _), .rotate(let id, _), .logs(let id, _, _),
            .start(let id), .stop(let id): id
        }
    }

    /// A real phone is someone's own, so it gets less than a test device does.
    public func isAllowed(onVirtual: Bool) -> Bool {
        switch self {
        case .rotate, .logs, .start, .stop, .startRecording, .stopRecording: onVirtual
        default: true
        }
    }

    /// The rig's wire and an iPhone's keyboard take printable ASCII only; a phone on this Mac takes anything.
    public static func canType(_ text: String, anyCharacter: Bool) -> Bool {
        anyCharacter || text.unicodeScalars.allSatisfy { $0 == "\n" || (0x20...0x7e).contains($0.value) }
    }

    /// For the person who watches. Never what was typed: it can be a password.
    public var words: String {
        switch self {
        case .list: "Listed the devices"
        case .screenshot(_, let isSaved): isSaved ? "Saved a screenshot" : "Took a screenshot"
        case .startRecording: "Started recording"
        case .stopRecording: "Saved a clip"
        case .tap: "Tapped"
        case .swipe: "Swiped"
        case .type(_, let text): "Typed \(text.count) \(text.count == 1 ? "character" : "characters")"
        case .press(_, let button): "Pressed \(button.rawValue)"
        case .appearance(_, let isDark): "Switched to \(isDark ? "dark" : "light") mode"
        case .launch(_, let app): "Opened \(app)"
        case .install(_, let path): "Installed \(URL(filePath: path).lastPathComponent)"
        case .rotate(_, let isLandscape): "Turned to \(isLandscape ? "landscape" : "portrait")"
        case .logs: "Read the logs"
        case .start: "Started"
        case .stop: "Shut down"
        }
    }
}

/// The tools as an agent is told of them, and the only way a call is made from what it sends.
public enum AgentTool: String, CaseIterable, Sendable {
    case list_devices, screenshot, start_recording, stop_recording, tap, swipe, type_text, press, set_appearance, launch_app, install_app
    case rotate, read_logs, start_device, stop_device

    enum Field: String {
        case device, x, y, from_x, from_y, to_x, to_y, duration_ms, text, button, mode, app_id, path, orientation, lines, level, save, seconds

        var schema: [String: Any] {
            switch self {
            case .device: ["type": "string", "description": "A device's id from list_devices"]
            case .x, .y, .from_x, .from_y, .to_x, .to_y: ["type": "number", "description": "A pixel of the last screenshot"]
            case .duration_ms: ["type": "integer", "minimum": 50, "maximum": 3000]
            case .text: ["type": "string", "maxLength": 500]
            case .button: ["type": "string", "enum": AgentCall.Button.allCases.map(\.rawValue)]
            case .mode: ["type": "string", "enum": ["light", "dark"]]
            case .app_id: ["type": "string", "description": "A bundle id or package name, such as com.apple.Preferences or com.android.settings"]
            case .path: ["type": "string", "description": "Absolute path of an app file on this Mac: .app or .apk"]
            case .orientation: ["type": "string", "enum": ["portrait", "landscape"]]
            case .lines: ["type": "integer", "minimum": 1, "maximum": 500]
            case .save: ["type": "boolean", "description": "Also saves it, full size, to Downloads and says where"]
            case .seconds: ["type": "integer", "minimum": 1, "maximum": 60, "description": "Ends by itself after this long. 30 if left out"]
            case .level: ["type": "string", "enum": AgentCall.Level.allCases.map(\.rawValue)]
            }
        }
    }

    var about: String {
        switch self {
        case .list_devices: "The devices this Mac can reach: real phones, and the emulators and simulators on this Mac and on a spare Mac."
        case .screenshot: "The device's screen. tap and swipe use this picture's pixels. Opens the device's window if needed."
        case .start_recording: "Starts a short clip of an emulator's or simulator's screen and returns at once. Do what the clip should show, then call stop_recording."
        case .stop_recording: "Ends the clip and says where in Downloads it is. Also for one that ended by itself."
        case .tap: "Taps the screen once."
        case .swipe: "Drags one finger across the screen."
        case .type_text: "Types into the field that has focus. A newline presses Enter."
        case .press: "Presses a button. back is Android only."
        case .set_appearance: "Switches a phone on this Mac to light or dark mode."
        case .launch_app: "Opens an installed app on a phone on this Mac."
        case .install_app: "Installs an app file from this Mac."
        case .rotate: "Turns an emulator or simulator."
        case .read_logs: "The last log lines of an emulator or simulator."
        case .start_device: "Starts an emulator or simulator that is off."
        case .stop_device: "Shuts down an emulator or simulator."
        }
    }

    var needed: [Field] {
        switch self {
        case .list_devices: []
        case .screenshot, .start_recording, .stop_recording, .read_logs, .start_device, .stop_device: [.device]
        case .tap: [.device, .x, .y]
        case .swipe: [.device, .from_x, .from_y, .to_x, .to_y]
        case .type_text: [.device, .text]
        case .press: [.device, .button]
        case .set_appearance: [.device, .mode]
        case .launch_app: [.device, .app_id]
        case .install_app: [.device, .path]
        case .rotate: [.device, .orientation]
        }
    }

    var optional: [Field] {
        switch self {
        case .screenshot: [.save]
        case .start_recording: [.seconds]
        case .swipe: [.duration_ms]
        case .read_logs: [.lines, .level]
        default: []
        }
    }

    var listing: [String: Any] {
        [
            "name": rawValue, "description": about,
            "inputSchema": [
                "type": "object", "additionalProperties": false, "required": needed.map(\.rawValue),
                "properties": Dictionary(uniqueKeysWithValues: (needed + optional).map { ($0.rawValue, $0.schema) }),
            ] as [String: Any],
        ]
    }

    /// Nil unless every argument is known, there and in bounds.
    func call(_ arguments: [String: Any]) -> AgentCall? {
        let known = Set((needed + optional).map(\.rawValue))
        guard Set(arguments.keys).isSubset(of: known), needed.allSatisfy({ arguments[$0.rawValue] != nil }) else { return nil }
        func has(_ field: Field) -> Bool { arguments[field.rawValue] != nil }
        func string(_ field: Field) -> String? { arguments[field.rawValue] as? String }
        func text(_ field: Field, _ pattern: Regex<Substring>) -> String? {
            string(field).flatMap { $0.wholeMatch(of: pattern) == nil ? nil : $0 }
        }
        func number(_ field: Field) -> Double? {
            // A true or false would read as 1 or 0.
            guard let value = arguments[field.rawValue] as? NSNumber, CFGetTypeID(value) != CFBooleanGetTypeID() else { return nil }
            return value.doubleValue >= 0 && value.doubleValue <= 20_000 ? value.doubleValue : nil
        }
        func whole(_ field: Field) -> Int? {
            number(field).flatMap { $0 == $0.rounded() ? Int($0) : nil }
        }
        func point(_ x: Field, _ y: Field) -> CGPoint? {
            guard let x = number(x), let y = number(y) else { return nil }
            return CGPoint(x: x, y: y)
        }
        if self == .list_devices { return .list }
        // The rig's own rule for a device's name, marked for one on this Mac; the app then looks for it in what it has.
        guard let device = text(.device, /(?:here\.)?[A-Za-z0-9][A-Za-z0-9._\-]{0,63}/) else { return nil }
        switch self {
        case .list_devices: return nil
        case .screenshot:
            guard has(.save) else { return .screenshot(device: device, isSaved: false) }
            // A 1 or a 0 would read as true or false.
            guard let save = arguments[Field.save.rawValue] as? NSNumber, CFGetTypeID(save) == CFBooleanGetTypeID() else { return nil }
            return .screenshot(device: device, isSaved: save.boolValue)
        case .start_recording:
            let seconds = has(.seconds) ? whole(.seconds) ?? 0 : 30
            return (1...60).contains(seconds) ? .startRecording(device: device, seconds: seconds) : nil
        case .stop_recording: return .stopRecording(device: device)
        case .tap: return point(.x, .y).map { .tap(device: device, at: $0) }
        case .swipe:
            let ms = has(.duration_ms) ? whole(.duration_ms) ?? 0 : 300
            guard let from = point(.from_x, .from_y), let to = point(.to_x, .to_y), (50...3000).contains(ms) else { return nil }
            return .swipe(device: device, from: from, to: to, ms: ms)
        case .type_text:
            guard let typed = string(.text), (1...500).contains(typed.count),
                typed.unicodeScalars.allSatisfy({ $0 == "\n" || !CharacterSet.controlCharacters.contains($0) })
            else { return nil }
            return .type(device: device, text: typed)
        case .press: return string(.button).flatMap(AgentCall.Button.init).map { .press(device: device, $0) }
        case .set_appearance: return text(.mode, /light|dark/).map { .appearance(device: device, isDark: $0 == "dark") }
        case .launch_app: return text(.app_id, /[A-Za-z0-9][A-Za-z0-9._\-]{0,154}/).map { .launch(device: device, app: $0) }
        case .install_app:
            guard let path = text(.path, /\/[^\x00-\x1f]{1,1023}/), path.hasSuffix(".app") || path.hasSuffix(".apk"),
                !path.split(separator: "/").contains("..")
            else { return nil }
            return .install(device: device, path: path)
        case .rotate: return text(.orientation, /portrait|landscape/).map { .rotate(device: device, isLandscape: $0 == "landscape") }
        case .read_logs:
            let lines = has(.lines) ? whole(.lines) ?? 0 : 100
            let level = has(.level) ? string(.level).flatMap(AgentCall.Level.init) : .info
            guard (1...500).contains(lines), let level else { return nil }
            return .logs(device: device, lines: lines, atLeast: level)
        case .start_device: return .start(device: device)
        case .stop_device: return .stop(device: device)
        }
    }
}

public enum AgentResult: Sendable, Equatable {
    case text(String)
    case image(png: Data, caption: String)
    case failed(String)
}

/// A screenshot is made small enough to send, and taps are read in its pixels.
public enum AgentScale {
    public static func fit(_ size: CGSize, longest: CGFloat = 1280) -> CGSize {
        let scale = min(1, longest / max(size.width, size.height, 1))
        return CGSize(width: (size.width * scale).rounded(), height: (size.height * scale).rounded())
    }
}
