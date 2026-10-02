import Foundation
import Yams

/// Reads `rules/*.yaml`.
public enum RuleLoader {

    public enum LoadError: Error, CustomStringConvertible {
        case unreadable(URL, underlying: String)
        case malformed(URL, detail: String)
        case duplicateIdentifier(URL, id: String)

        public var description: String {
            switch self {
            case .unreadable(let url, let underlying):
                "cannot read \(url.lastPathComponent): \(underlying)"
            case .malformed(let url, let detail):
                "\(url.lastPathComponent) is not a valid rule file: \(detail)"
            case .duplicateIdentifier(let url, let id):
                "\(url.lastPathComponent) defines the rule id \"\(id)\" twice"
            }
        }
    }

    public static func load(contentsOf url: URL) throws -> RuleSet {
        let text: String
        do {
            text = try String(contentsOf: url, encoding: .utf8)
        } catch {
            throw LoadError.unreadable(url, underlying: error.localizedDescription)
        }
        return try load(yaml: text, from: url)
    }

    public static func load(yaml: String, from url: URL) throws -> RuleSet {
        let set: RuleSet
        do {
            set = try YAMLDecoder().decode(RuleSet.self, from: yaml)
        } catch {
            throw LoadError.malformed(url, detail: "\(error)")
        }
        var seen = Set<String>()
        for rule in set.rules where !seen.insert(rule.id).inserted {
            throw LoadError.duplicateIdentifier(url, id: rule.id)
        }
        return set
    }

    /// Loads `default.yaml` and then the named profile on top of it. `default.yaml` always
    /// applies; the profile layers over it and may switch individual rules off.
    public static func load(profile: String, in directory: URL) throws -> RuleSet {
        var set = try load(contentsOf: directory.appendingPathComponent("default.yaml"))
        guard profile != "default" else { return set }
        let profileURL =
            directory
            .appendingPathComponent(profile)
            .appendingPathExtension("yaml")
        if FileManager.default.fileExists(atPath: profileURL.path) {
            set = set.merged(with: try load(contentsOf: profileURL))
        }
        return set
    }
}
