import Foundation
import Yams

/// Converts a flat vocabulary list and a list of corrections into dictionary entries.
///
/// This exists for vocabulary that was collected before this project did: a file of terms
/// grouped under headings, and a file of `from` and `to` pairs recording what recognition
/// wrote and what was meant. Both are the same information the dictionary holds, in another
/// shape. A term is a canonical form, and a correction is an alias of the term it corrects
/// to.
///
/// Every alias produced here was observed in real dictation and corrected by a person, which
/// is the standard `AGENTS.md` sets for an alias that is applied silently. Nothing is
/// guessed, and nothing is matched by sound.
public enum VocabularyImporter {

    /// The category for corrections whose target is an ordinary word rather than a listed
    /// term, such as a misheard idiom.
    public static let correctionsCategory = "corrections"

    public struct Correction: Sendable, Equatable {
        public var from: String
        public var to: String

        public init(from: String, to: String) {
            self.from = from
            self.to = to
        }
    }

    public struct Skipped: Sendable, Equatable {
        public var item: String
        public var reason: String
    }

    public struct Outcome: Sendable {
        /// In category order, then in the order the source listed them.
        public var entries: [DictionaryEntry]
        /// Whatever could not be carried over, with the reason, so nothing vanishes quietly.
        public var skipped: [Skipped]

        public var aliasCount: Int { entries.reduce(0) { $0 + $1.aliases.count } }
    }

    public enum ImportError: Error, CustomStringConvertible {
        case malformed(String)

        public var description: String {
            switch self {
            case .malformed(let detail): detail
            }
        }
    }

    // MARK: - Converting

    public static func convert(
        terms: [(category: String, terms: [String])],
        corrections: [Correction]
    ) -> Outcome {
        var entries: [DictionaryEntry] = []
        var skipped: [Skipped] = []
        // Lowercased, because the dictionary matches Latin text regardless of case.
        var positionByForm: [String: Int] = [:]

        for group in terms {
            for raw in group.terms {
                let term = raw.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !term.isEmpty else { continue }
                guard positionByForm[term.lowercased()] == nil else {
                    skipped.append(Skipped(item: term, reason: "listed more than once"))
                    continue
                }
                positionByForm[term.lowercased()] = entries.count
                entries.append(DictionaryEntry(canonical: term, category: group.category))
            }
        }

        var targetByAlias: [String: String] = [:]
        for correction in corrections {
            let from = correction.from.trimmingCharacters(in: .whitespacesAndNewlines)
            let to = correction.to.trimmingCharacters(in: .whitespacesAndNewlines)
            let label = "\(from) -> \(to)"
            guard !from.isEmpty, !to.isEmpty else {
                skipped.append(Skipped(item: label, reason: "one side is empty"))
                continue
            }
            guard from.lowercased() != to.lowercased() else {
                skipped.append(Skipped(item: label, reason: "both sides are the same"))
                continue
            }
            // One character replaced everywhere is a different word in most of the places it
            // appears. The source format has a context-bound kind of rule for those.
            guard from.count > 1 else {
                skipped.append(
                    Skipped(item: label, reason: "a single character is too short to replace"))
                continue
            }
            // The alias is itself listed as a correct term, so the two sources disagree
            // about whether it is an error.
            guard positionByForm[from.lowercased()] == nil else {
                skipped.append(
                    Skipped(item: label, reason: "\(from) is also listed as a correct term"))
                continue
            }
            if let earlier = targetByAlias[from.lowercased()] {
                if earlier.lowercased() != to.lowercased() {
                    skipped.append(
                        Skipped(item: label, reason: "\(from) already corrects to \(earlier)"))
                }
                continue
            }
            targetByAlias[from.lowercased()] = to

            if let position = positionByForm[to.lowercased()] {
                entries[position].aliases.append(from)
            } else {
                positionByForm[to.lowercased()] = entries.count
                entries.append(
                    DictionaryEntry(
                        canonical: to, aliases: [from], category: correctionsCategory))
            }
        }

        // Grouped by category for the file, keeping the source order inside each.
        let categories = Array(Set(entries.map(\.category))).sorted()
        let grouped = categories.flatMap { category in
            entries.filter { $0.category == category }
        }
        return Outcome(entries: grouped, skipped: skipped)
    }

    // MARK: - Reading the source files

    /// Reads a file of terms: a mapping from heading to a list of plain values.
    public static func parseTerms(yaml: String) throws -> [(category: String, terms: [String])] {
        guard let root = try Yams.load(yaml: yaml) as? [String: Any] else {
            throw ImportError.malformed("the terms file is not a mapping of headings to lists")
        }
        return try root.keys.sorted().map { category in
            guard let items = root[category] as? [Any] else {
                throw ImportError.malformed("\"\(category)\" in the terms file is not a list")
            }
            // A bare number such as 2077 is a term too; YAML just read it as a number.
            let terms = items.compactMap { item -> String? in
                switch item {
                case let text as String: text
                case let number as Int: String(number)
                case let number as Double: String(number)
                default: nil
                }
            }
            return (category: category, terms: terms)
        }
    }

    /// Reads a corrections file.
    ///
    /// - Returns: the unconditional pairs, and how many context-bound rules were present.
    ///   Those are regular expressions over the surrounding sentence, which a dictionary
    ///   entry cannot express, so they are counted rather than converted.
    public static func parseCorrections(yaml: String) throws
        -> (corrections: [Correction], contextRuleCount: Int)
    {
        guard let root = try Yams.load(yaml: yaml) as? [String: Any] else {
            throw ImportError.malformed("the corrections file is not a mapping")
        }
        let simple = root["simple_replacements"] as? [Any] ?? []
        let corrections = simple.compactMap { item -> Correction? in
            guard let pair = item as? [String: Any],
                let from = scalar(pair["from"]), let to = scalar(pair["to"])
            else { return nil }
            return Correction(from: from, to: to)
        }
        let contextual = (root["context_replacements"] as? [Any])?.count ?? 0
        return (corrections, contextual)
    }

    private static func scalar(_ value: Any?) -> String? {
        switch value {
        case let text as String: text
        case let number as Int: String(number)
        case let number as Double: String(number)
        default: nil
        }
    }

    // MARK: - Writing the dictionary file

    /// Renders entries as a dictionary file `DictionaryLoader` reads back unchanged.
    ///
    /// - Parameter header: comment lines for the top of the file, without the leading `#`.
    public static func render(_ entries: [DictionaryEntry], header: [String] = []) -> String {
        var lines = header.map { $0.isEmpty ? "#" : "# \($0)" }
        var current: String?
        for entry in entries {
            if entry.category != current {
                current = entry.category
                if !lines.isEmpty { lines.append("") }
                lines.append("\(quoted(entry.category)):")
            }
            lines.append("  - canonical: \(quoted(entry.canonical))")
            if !entry.aliases.isEmpty {
                let aliases = entry.aliases.map(quoted).joined(separator: ", ")
                lines.append("    aliases: [\(aliases)]")
            }
        }
        return lines.joined(separator: "\n") + "\n"
    }

    /// Always quoted. Deciding which strings YAML would misread unquoted is its own source
    /// of bugs: `2077`, `yes`, `null` and anything starting with `.` or `@` all qualify.
    private static func quoted(_ text: String) -> String {
        let escaped =
            text
            .replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "\"", with: "\\\"")
        return "\"\(escaped)\""
    }
}
