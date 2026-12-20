import Foundation
import Yams

/// Reads `dictionary/*.yaml` into a `TermDictionary`.
public enum DictionaryLoader {

    public enum LoadError: Error, CustomStringConvertible {
        case unreadable(URL, underlying: String)
        case malformed(URL, detail: String)
        case missingCanonical(URL, category: String, index: Int)
        /// An entry has a key this does not read. `meant` is the key it was probably
        /// meant to be, when one is near enough to say.
        case unknownKey(
            URL, category: String, index: Int, canonical: String, key: String, meant: String?)
        /// An entry's `match` is neither of the two there are.
        case unknownMatch(URL, category: String, index: Int, canonical: String, value: String)

        public var description: String {
            switch self {
            case .unreadable(let url, let underlying):
                "cannot read \(url.lastPathComponent): \(underlying)"
            case .malformed(let url, let detail):
                "\(url.lastPathComponent) is not a valid dictionary file: \(detail)"
            case .missingCanonical(let url, _, _), .unknownKey(let url, _, _, _, _, _),
                .unknownMatch(let url, _, _, _, _):
                "\(url.lastPathComponent): \(detail)"
            }
        }

        /// What is wrong, without the file's name.
        public var detail: String {
            switch self {
            case .unreadable(_, let underlying):
                return "it cannot be read: \(underlying)"
            case .malformed(_, let detail):
                return "it is not a valid dictionary file: \(detail)"
            case .missingCanonical(_, let category, let index):
                return "entry \(index + 1) under \"\(category)\" has no canonical form"
            case .unknownKey(_, let category, let index, let canonical, let key, let meant):
                let hint = meant.map { "; did you mean \"\($0)\"?" } ?? ""
                return "entry \(index + 1) under \"\(category)\" (\(canonical)) has the key "
                    + "\"\(key)\", which is not one a dictionary entry has\(hint)"
            case .unknownMatch(_, let category, let index, let canonical, let value):
                return "entry \(index + 1) under \"\(category)\" (\(canonical)) says match: "
                    + "\(value); it is exact or phonetic"
            }
        }
    }

    /// The shape of one entry on disk. `category` is not written in the file; it comes from
    /// the top-level key, so that the file stays as short as the project's examples.
    ///
    /// Read by hand and not by the synthesised decoder, which passes over a key it does
    /// not know without a word. `not_preceded_by` for `notPrecededBy` loaded without
    /// complaint and left the entry with no condition, so a word guarded against being
    /// part of another was changed everywhere. Every key in the file is looked at, and
    /// one that is not an entry's is kept to be reported with the entry it was in.
    private struct RawEntry: Decodable {
        var canonical: String?
        var aliases: [String]?
        var match: String?
        var notFollowedBy: [String]?
        var notPrecededBy: [String]?
        var note: String?
        var extends: Bool?
        var unknown: [String] = []

        static let known = [
            "canonical", "aliases", "match", "notFollowedBy", "notPrecededBy", "note", "extends",
        ]

        private struct Key: CodingKey {
            var stringValue: String
            var intValue: Int? { nil }
            init(_ name: String) { stringValue = name }
            init?(stringValue: String) { self.stringValue = stringValue }
            init?(intValue: Int) { nil }
        }

        init(from decoder: any Decoder) throws {
            let container = try decoder.container(keyedBy: Key.self)
            canonical = try container.decodeIfPresent(String.self, forKey: Key("canonical"))
            aliases = try container.decodeIfPresent([String].self, forKey: Key("aliases"))
            match = try container.decodeIfPresent(String.self, forKey: Key("match"))
            notFollowedBy = try container.decodeIfPresent(
                [String].self, forKey: Key("notFollowedBy"))
            notPrecededBy = try container.decodeIfPresent(
                [String].self, forKey: Key("notPrecededBy"))
            note = try container.decodeIfPresent(String.self, forKey: Key("note"))
            extends = try container.decodeIfPresent(Bool.self, forKey: Key("extends"))
            unknown = container.allKeys.map(\.stringValue)
                .filter { !Self.known.contains($0) }.sorted()
        }
    }

    /// The key a misspelled one was probably meant to be, or nil when none is near.
    ///
    /// The same letters whatever their capitals and whatever joins them, which is the
    /// usual slip (`not_preceded_by`, `notprecededby`), or within a letter or two of one
    /// (`alias`, `notPreceededBy`). A short key is allowed one letter only: `name` is two
    /// letters from `note` and was not meant to be it.
    static func nearestKey(to key: String) -> String? {
        func plain(_ text: String) -> [Character] {
            Array(text.lowercased().filter { $0.isLetter })
        }
        let written = plain(key)
        let near = RawEntry.known.compactMap { known -> (String, Int)? in
            let letters = plain(known)
            let apart = distance(written, letters)
            return apart <= min(2, max(1, letters.count / 3)) ? (known, apart) : nil
        }
        return near.min { $0.1 < $1.1 }?.0
    }

    /// How many letters must be added, removed or changed to make one of the other.
    private static func distance(_ first: [Character], _ second: [Character]) -> Int {
        var row = Array(0...second.count)
        for (i, a) in first.enumerated() {
            var previous = row[0]
            row[0] = i + 1
            for (j, b) in second.enumerated() {
                let above = row[j + 1]
                row[j + 1] = min(previous + (a == b ? 0 : 1), above + 1, row[j] + 1)
                previous = above
            }
        }
        return row[second.count]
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
                if let key = item.unknown.first {
                    throw LoadError.unknownKey(
                        url, category: category, index: position, canonical: canonical,
                        key: key, meant: nearestKey(to: key))
                }
                // A value that is neither used to mean `exact`, so somebody who wrote
                // `phonetics` got an entry that never matched by sound and was not told.
                guard let policy = MatchPolicy(rawValue: item.match ?? MatchPolicy.exact.rawValue)
                else {
                    throw LoadError.unknownMatch(
                        url, category: category, index: position, canonical: canonical,
                        value: item.match ?? "")
                }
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
        var merged = TermDictionary()
        for url in files(in: directory) {
            merged.merge(try load(contentsOf: url))
        }
        return merged
    }

    /// Loads a person's own dictionary folder, in the same order.
    ///
    /// A file that cannot be used is left out and reported, and the others are still
    /// read: see `PersonalFileProblem`. It used to stop everything: the pipeline could not
    /// be built, the sentence just spoken was lost, and all the app could say was that
    /// recognition had failed. A folder that does not exist is not a problem.
    public static func loadPersonal(in directory: URL) -> (
        dictionary: TermDictionary, problems: [PersonalFileProblem]
    ) {
        var merged = TermDictionary()
        var problems: [PersonalFileProblem] = []
        for url in files(in: directory) {
            // Said with its folder when it is in one, since two files may share a name.
            let inProjects = url.deletingLastPathComponent().lastPathComponent == "projects"
            let name = (inProjects ? "projects/" : "") + url.lastPathComponent
            do {
                merged.merge(try load(contentsOf: url))
            } catch let error as LoadError {
                problems.append(
                    PersonalFileProblem(kind: .dictionary, file: name, detail: error.detail))
            } catch {
                problems.append(
                    PersonalFileProblem(kind: .dictionary, file: name, detail: "\(error)"))
            }
        }
        return (merged, problems)
    }

    /// The files of a dictionary folder, in the order they are read.
    public static func files(in directory: URL) -> [URL] {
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
        return global + topics + projects + taught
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
