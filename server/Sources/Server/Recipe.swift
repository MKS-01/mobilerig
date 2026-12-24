// mobilerig.toml: what a project says about building it. Only as much TOML as that takes: tables, and keys
// with string values. A key that would be silently ignored is refused.
import Foundation

public let recipeFile = "mobilerig.toml"

public struct Recipe: Equatable, Sendable {
    public var name: String
    /// Where `debug` runs and `artifact` is looked for.
    public var dir = "."
    /// Runs in the project root before the build, e.g. installing dependencies.
    public var prepare: String?
    public var debug: String
    /// A glob for the APK or the simulator .app, relative to `dir`.
    public var artifact: String
}

/// Says which key is wrong, never a path on this machine.
public struct RecipeError: LocalizedError, Equatable {
    public let why: String
    public init(_ why: String) { self.why = why }
    public var errorDescription: String? { why }
}

/// `[table]` -> key -> string.
private struct Toml {
    private var text: [Character]
    private var at = 0
    private var line = 1

    init(_ source: String) { text = Array(source.replacingOccurrences(of: "\r\n", with: "\n")) }

    private var peek: Character? { at < text.count ? text[at] : nil }
    private mutating func next() -> Character? {
        guard at < text.count else { return nil }
        defer { at += 1 }
        if text[at] == "\n" { line += 1 }
        return text[at]
    }
    private func broken(_ what: String) -> RecipeError { RecipeError("\(recipeFile) is not valid: line \(line): \(what)") }
    private func starts(_ s: String) -> Bool { text[at...].starts(with: s) }

    /// Spaces, and with `lines` also blank lines and comments.
    private mutating func skip(lines: Bool) {
        while let c = peek {
            if c == " " || c == "\t" || (lines && c == "\n") {
                _ = next()
            } else if c == "#" {
                while let c = peek, c != "\n" { _ = next() }
            } else {
                return
            }
        }
    }

    private mutating func word() throws -> String {
        var out = ""
        while let c = peek, c.isASCII, c.isLetter || c.isNumber || c == "_" || c == "-" { out.append(next()!) }
        guard !out.isEmpty else { throw broken("a name was expected") }
        return out
    }

    private mutating func expect(_ c: Character) throws {
        skip(lines: false)
        guard next() == c else { throw broken("\"\(c)\" was expected") }
    }

    /// "basic", 'literal', and their triple-quoted forms.
    private mutating func string() throws -> String {
        skip(lines: false)
        guard let quote = peek, quote == "\"" || quote == "'" else { throw broken("only text values are used, in quotes") }
        let triple = String(repeating: quote, count: 3)
        let long = starts(triple)
        at += long ? 3 : 1
        if long, peek == "\n" { _ = next() }
        var out = ""
        while true {
            if long ? starts(triple) : peek == quote {
                at += long ? 3 : 1
                return out
            }
            guard let c = next(), long || c != "\n" else { throw broken("the text has no closing quote") }
            guard c == "\\", quote == "\"" else {
                out.append(c)
                continue
            }
            guard let escaped = next() else { throw broken("the text has no closing quote") }
            switch escaped {
            case "n": out.append("\n")
            case "t": out.append("\t")
            case "r": out.append("\r")
            case "\"", "\\": out.append(escaped)
            case "u", "U":
                let digits = String((0..<(escaped == "u" ? 4 : 8)).compactMap { _ in next() })
                guard let value = UInt32(digits, radix: 16), let scalar = Unicode.Scalar(value) else { throw broken("bad \\u escape") }
                out.unicodeScalars.append(scalar)
            case _ where long && (escaped == " " || escaped == "\t" || escaped == "\n"):
                // A backslash at the end of a line, spaces after it or not, joins it to the next.
                var ended = escaped == "\n"
                while let c = peek, c == " " || c == "\t" || c == "\n" { ended = next() == "\n" || ended }
                guard ended else { throw broken("unknown escape") }
            default: throw broken("unknown escape \\\(escaped)")
            }
        }
    }

    mutating func parse() throws -> [String: [String: String]] {
        var tables: [String: [String: String]] = [:]
        var table: String?
        while true {
            skip(lines: true)
            guard let c = peek else { return tables }
            if c == "[" {
                _ = next()
                skip(lines: false)
                let name = try word()
                try expect("]")
                guard tables[name] == nil else { throw broken("[\(name)] is there twice") }
                (tables[name], table) = ([:], name)
            } else {
                let key = try word()
                guard let table else { throw RecipeError("\(recipeFile): \(key): put it under [project], [android] or [ios]") }
                try expect("=")
                guard tables[table]?[key] == nil else { throw broken("\(key) is there twice") }
                tables[table]?[key] = try string()
            }
            skip(lines: false)
            if let c = peek, c != "\n" { throw broken("one thing per line") }
        }
    }
}

public func parseRecipe(_ source: String, for platform: Device.Platform = .android) throws -> Recipe {
    guard let recipe = try parseRecipes(source)[platform] else { throw RecipeError("\(recipeFile) has no [\(platform.rawValue)]") }
    return recipe
}

/// Every platform the file has. All of it is checked, whichever one is built.
public func parseRecipes(_ source: String) throws -> [Device.Platform: Recipe] {
    guard source.utf8.count <= 16 * 1024 else { throw RecipeError("\(recipeFile) is over 16 KB") }
    var toml = Toml(source)
    var tables = try toml.parse()

    func wrong(_ key: String, _ why: String) -> RecipeError { RecipeError("\(recipeFile): \(key): \(why)") }
    for name in tables.keys.sorted() where !["project", "android", "ios"].contains(name) { throw wrong(name, "unknown table") }
    var project = tables.removeValue(forKey: "project") ?? [:]
    /// A path inside the project: relative, and never climbing out of it.
    func inside(_ key: String, _ value: String) throws -> String {
        guard (1...256).contains(value.utf16.count), !value.hasPrefix("/"), !value.split(separator: "/").contains("..") else {
            throw wrong(key, "must stay inside the project")
        }
        return value
    }

    guard let name = project.removeValue(forKey: "name"), Name.isProject(name) else {
        throw wrong("project.name", "letters, digits, - and _, at most 48")
    }
    if let extra = project.keys.sorted().first { throw wrong("project.\(extra)", "unknown key") }

    var recipes: [Device.Platform: Recipe] = [:]
    for platform in [Device.Platform.android, .ios] {
        let table = platform.rawValue
        guard var keys = tables[table] else { continue }
        func command(_ key: String) throws -> String? {
            guard let value = keys.removeValue(forKey: key) else { return nil }
            guard (1...2000).contains(value.utf16.count) else { throw wrong("\(table).\(key)", "must be 1 to 2000 characters") }
            return value
        }
        let dir = try inside("\(table).dir", keys.removeValue(forKey: "dir") ?? ".")
        let prepare = try command("prepare")
        guard let debug = try command("debug") else { throw wrong("\(table).debug", "is missing") }
        guard let artifact = keys.removeValue(forKey: "artifact") else { throw wrong("\(table).artifact", "is missing") }
        if let extra = keys.keys.sorted().first { throw wrong("\(table).\(extra)", "unknown key") }
        recipes[platform] = Recipe(name: name, dir: dir, prepare: prepare, debug: debug, artifact: try inside("\(table).artifact", artifact))
    }
    guard !recipes.isEmpty else { throw RecipeError("\(recipeFile) needs [android] or [ios]") }
    return recipes
}
