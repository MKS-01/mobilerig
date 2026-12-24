import Foundation
import MobileRigStream

/// The rig's own window makes and deletes devices through `mobilerigd devices`, run as _mobilerig: this Mac holds no key
/// to ask the server with. Nothing here goes through a shell, so a typed name stays one word.
public enum RigDevices {
    public struct Item: Decodable, Sendable, Identifiable, Equatable {
        public let device: RigDevice
        public let belongings: RigBelongings
        public var id: String { device.avd }

        public init(device: RigDevice, belongings: RigBelongings) { (self.device, self.belongings) = (device, belongings) }
    }

    private struct Answer: Decodable {
        let ok: Bool
        let text: String
    }

    private struct Progress: Decodable {
        let doneBytes, totalBytes: Int
    }

    private static func command(_ words: [String], heard: (@Sendable (String) -> Void)? = nil) async throws -> Shell.Result {
        try await Shell.run("/usr/bin/sudo", ["-n", "-H", "-u", "_mobilerig", RigSetup.server, "devices"] + words, heard: heard)
    }

    private static func read<T: Decodable>(_ words: [String], as type: T.Type) async throws -> T {
        let result = try await command(words)
        guard result.ok, let value = try? JSONDecoder().decode(type, from: Data(result.out.utf8)) else { throw tooOld }
        return value
    }

    private static let tooOld = Shell.Failure("The rig server did not answer. Press Check every step again.")

    public static func list() async throws -> [Item] { try await read(["list"], as: [Item].self) }
    public static func catalog() async throws -> RigCatalog { try await read(["catalog"], as: RigCatalog.self) }

    /// Returns when it is there. `heard` gets how far a download is.
    public static func add(_ new: RigNewDevice, heard: @escaping @Sendable (_ done: Int, _ total: Int) -> Void) async throws {
        try check(await command(["add", new.model, new.system, new.name]) { piece in
            if let now = last(piece, as: Progress.self) { heard(now.doneBytes, now.totalBytes) }
        })
    }

    public static func delete(_ item: Item) async throws { try check(await command(["delete", item.id, item.belongings.key])) }

    /// Ends an `add`. By _mobilerig itself: this user can't signal its processes, nor sudo's.
    public static func cancelAdding() async {
        _ = try? await Shell.run("/usr/bin/sudo", ["-n", "-u", "_mobilerig", "/usr/bin/pkill", "-TERM", "-f", "^\(RigSetup.server) devices add "])
    }

    private static func check(_ result: Shell.Result) throws {
        guard let answer = last(result.out, as: Answer.self) else { throw tooOld }
        guard answer.ok else { throw Shell.Failure(answer.text) }
    }

    /// The last whole line of that kind. A piece of output may end in the middle of one.
    private static func last<T: Decodable>(_ text: String, as type: T.Type) -> T? {
        for line in text.split(separator: "\n").reversed() {
            if let value = try? JSONDecoder().decode(type, from: Data(line.utf8)) { return value }
        }
        return nil
    }
}
