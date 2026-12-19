import Foundation
import Yams

/// Reads `dictionary/*.yaml` into a `TermDictionary`.
public enum DictionaryLoader {

    public enum LoadError: Error, CustomStringConvertible {
        case unreadable(URL, underlying: String)
        case malformed(URL, detail: String)
        case missingCanonical(URL, category: String, index: Int)

        public var description: String {
            switch self {
            case .unreadable(let url, let underlying):
                "cannot read \(url.lastPathComponent): \(underlying)"
            case .malformed(let url, let detail):
                "\(url.lastPathComponent) is not a valid dictionary file: \(detail)"
            case .missingCanonical(let url, let category, let index):
                "\(url.lastPathComponent): entry \(index + 1) under \"\(category)\" has no canonical form"
            }
        }
    }

    /// The shape of one entry on disk. `category` is not written in the file; it comes from
    /// the top-level key, so that the file stays as short as the project's examples.
    private struct RawEntry: Decodable {
        var canonical: String?
        var aliases: [String]?
        var match: String?
        var notFollowedBy: [String]?
        var notPrecededBy: [String]?
        var note: String?
        var extends: Bool?
    }

    /// Loads one file. The top-level keys are categories.
    public static func load(contentsOf url: URL) throws -> TermDictionary {
        let text: String
        do {
            text = try String(contentsOf: url, encoding: .utf8)
        } catch {
            throw LoadError.unreadable(url, underlying: error.localizedDescription)
        }
        return try load(yaml: text, from: url)
    }

    public static func load(yaml: String, from url: URL) throws -> TermDictionary {
        let decoder = YAMLDecoder()
        let raw: [String: [RawEntry]]
        do {
            raw = try decoder.decode([String: [RawEntry]].self, from: yaml)
        } catch {
            throw LoadError.malformed(url, detail: "\(error)")
        }

        var entries: [DictionaryEntry] = []
        // Sorted so that loading is deterministic; YAML mappings are unordered.
        for category in raw.keys.sorted() {
            for (position, item) in (raw[category] ?? []).enumerated() {
                guard let canonical = item.canonical, !canonical.isEmpty else {
                    throw LoadError.missingCanonical(url, category: category, index: position)
                }
                let policy = item.match.flatMap(MatchPolicy.init(rawValue:)) ?? .exact
                entries.append(
                    DictionaryEntry(
                        canonical: canonical,
                        aliases: item.aliases ?? [],
                        match: policy,
                        notFollowedBy: item.notFollowedBy ?? [],
                        notPrecededBy: item.notPrecededBy ?? [],
                        note: item.note,
                        category: category,
                        extends: item.extends ?? false
                    ))
            }
        }
        return TermDictionary(entries: entries)
    }

    /// Loads a directory in the project's precedence order: `global.yaml` first, then the
    /// topic files in name order, then everything under `projects/`, then what the person
    /// taught the app from its window. Later entries win.
    ///
    /// The taught file is last because it is the taught file and not because of where its
    /// name sorts: a person may call a file of their own anything.
    public static func loadDirectory(_ directory: URL) throws -> TermDictionary {
        let manager = FileManager.default
        func yamlFiles(in folder: URL) -> [URL] {
            let contents =
                (try? manager.contentsOfDirectory(
                    at: folder,
                    includingPropertiesForKeys: nil,
                    options: [.skipsHiddenFiles]
                )) ?? []
            return contents.filter { $0.pathExtension == "yaml" }.sorted { $0.path < $1.path }
        }

        let top = yamlFiles(in: directory)
        let global = top.filter { $0.lastPathComponent == "global.yaml" }
        let taught = top.filter { $0.lastPathComponent == TaughtTerms.fileName }
        let topics = top.filter {
            $0.lastPathComponent != "global.yaml" && $0.lastPathComponent != TaughtTerms.fileName
        }
        let projects = yamlFiles(in: directory.appendingPathComponent("projects"))

        var merged = TermDictionary()
        for url in global + topics + projects + taught {
            merged.merge(try load(contentsOf: url))
        }
        return merged
    }

    /// Loads a named subset, which is what an acceptance fixture's `dictionaries:` list
    /// selects. Names are file stems, and may include a `projects/` prefix.
    public static func load(names: [String], in directory: URL) throws -> TermDictionary {
        var merged = TermDictionary()
        for name in names {
            let url =
                directory
                .appendingPathComponent(name)
                .appendingPathExtension("yaml")
            merged.merge(try load(contentsOf: url))
        }
        return merged
    }
}
