// A GitHub repo as a build asks for it and a Mac reads it. The rig and the app both check it: it goes onto ssh's command line.

public struct GitRepo: Sendable, Equatable {
    public let owner: String
    /// Without `.git`.
    public let name: String
    public var words: String { "\(owner)/\(name)" }

    /// `owner/name`, with `.git` or without. Nil for anything else.
    public init?(_ text: String) {
        guard let found = text.wholeMatch(of: /\/?([^\/]+)\/([A-Za-z0-9._\-]{1,100}?)(\.git)?\/?/), Self.isOwner(String(found.1)) else { return nil }
        let name = String(found.2)
        guard name != ".", name != ".." else { return nil }
        (owner, self.name) = (String(found.1), name)
    }

    public static func isOwner(_ text: String) -> Bool { text.wholeMatch(of: /[A-Za-z0-9][A-Za-z0-9_\-]{0,38}/) != nil }

    /// GitHub does not tell capitals apart.
    public func isOwned(byOneOf owners: some Sequence<String>) -> Bool { owners.contains { $0.lowercased() == owner.lowercased() } }

    /// The most owners one project's builds may read from.
    public static let mostOwners = 20
}
