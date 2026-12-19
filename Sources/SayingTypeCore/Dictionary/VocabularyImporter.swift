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
///
/// The corrections file has a second kind of entry, for a word that is wrong only in some
/// company: a regular expression over the sentence and what to write instead. A dictionary
/// entry cannot say that, and a rule can, so those become a file of personal rules.
public enum VocabularyImporter {

    /// A correction that depends on what is around it, as the source wrote it: a regular
    /// expression in the dialect of Python's `re`, and a replacement that names groups as
    /// `\1`.
    public struct ContextRule: Sendable, Equatable {
        public var pattern: String
        public var replace: String
        public var note: String?

        public init(pattern: String, replace: String, note: String? = nil) {
            self.pattern = pattern
            self.replace = replace
            self.note = note
        }
    }

    public struct RuleOutcome: Sendable {
        /// In the order the source listed them, which is the order they run in.
        public var rules: [Rule]
        public var skipped: [Skipped]
    }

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
    /// - Returns: the unconditional pairs, and the context-bound rules as they were
    ///   written. One with a part missing comes back with that part empty, for
    ///   `convert(contextRules:name:)` to report.
    public static func parseCorrections(yaml: String) throws
        -> (corrections: [Correction], contextRules: [ContextRule])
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
        let contextual = (root["context_replacements"] as? [Any] ?? []).map { item in
            let fields = item as? [String: Any] ?? [:]
            return ContextRule(
                pattern: scalar(fields["pattern"]) ?? "",
                replace: scalar(fields["replace"]) ?? "",
                note: scalar(fields["note"]))
        }
        return (corrections, contextual)
    }

    // MARK: - Converting context-bound rules

    /// Turns context-bound corrections into rules the rule engine reads.
    ///
    /// The pattern is carried over nearly as it is: the two dialects agree on everything
    /// these corrections use, and where they do not the rule is left out and said so.
    /// The replacement is rewritten, `\1` to `$1`. Nothing is guessed. A rule that the
    /// engine could not run, or that would run on every sentence, is skipped with its
    /// reason.
    ///
    /// - Parameter name: goes into each rule's identifier, with a number made from the
    ///   rule's own text. So an identifier survives the source being reordered or added
    ///   to, which matters because a person switches a rule off by naming it.
    public static func convert(contextRules: [ContextRule], name: String) -> RuleOutcome {
        var rules: [Rule] = []
        var skipped: [Skipped] = []
        var seen = Set<String>()
        for source in contextRules {
            let pattern = source.pattern.trimmingCharacters(in: .whitespacesAndNewlines)
            let label = source.note.map { "\(pattern) (\($0))" } ?? pattern
            guard !pattern.isEmpty else {
                skipped.append(Skipped(item: source.note ?? "a rule", reason: "it has no pattern"))
                continue
            }
            guard let template = template(fromPython: source.replace) else {
                skipped.append(
                    Skipped(
                        item: label,
                        reason: "its replacement names a group by name, which is not carried over"
                    ))
                continue
            }
            let identifier =
                "imported.\(name).\(fingerprint(pattern + "\u{1F}" + source.replace))"
            guard seen.insert(identifier).inserted else {
                skipped.append(Skipped(item: label, reason: "listed more than once"))
                continue
            }
            let rule = Rule(
                id: identifier,
                description: source.note ?? "",
                match: RulePattern(regex: expression(fromPython: pattern)),
                replace: template)
            if let fault = RuleLoader.fault(in: rule) {
                skipped.append(Skipped(item: label, reason: fault))
                continue
            }
            // A correction is of something. One that can match where there is nothing
            // would write its replacement into every sentence, at every position.
            if let regex = try? NSRegularExpression(pattern: rule.match.regex ?? ""),
                regex.firstMatch(in: "", range: NSRange(location: 0, length: 0)) != nil
            {
                skipped.append(
                    Skipped(item: label, reason: "its pattern matches where there is nothing"))
                continue
            }
            rules.append(rule)
        }
        return RuleOutcome(rules: rules, skipped: skipped)
    }

    /// Python writes a named group `(?P<name>...)` and a reference back to it `(?P=name)`.
    static func expression(fromPython pattern: String) -> String {
        pattern
            .replacingOccurrences(of: "(?P<", with: "(?<")
            .replacingOccurrences(
                of: #"\(\?P=(\w+)\)"#, with: #"\\k<$1>"#, options: .regularExpression)
    }

    /// A replacement as the rule engine reads one, or nil when it cannot be said.
    ///
    /// Python names a group `\1` or `\g<1>` and means a dollar sign literally. Here a
    /// group is `$1`, and a dollar sign or a backslash meant literally has a backslash
    /// before it.
    static func template(fromPython replacement: String) -> String? {
        let characters = Array(replacement)
        var output = ""
        var index = 0
        while index < characters.count {
            let character = characters[index]
            guard character == "\\", index + 1 < characters.count else {
                output += character == "$" || character == "\\" ? "\\\(character)" : "\(character)"
                index += 1
                continue
            }
            let next = characters[index + 1]
            if next.isASCII, next.isNumber {
                var end = index + 2
                if end < characters.count, characters[end].isASCII, characters[end].isNumber {
                    end += 1
                }
                output += "$" + String(characters[(index + 1)..<end])
                index = end
            } else if next == "g", index + 2 < characters.count, characters[index + 2] == "<",
                let close = characters[(index + 3)...].firstIndex(of: ">")
            {
                let name = String(characters[(index + 3)..<close])
                guard !name.isEmpty, name.allSatisfy({ $0.isASCII && $0.isNumber }) else {
                    return nil
                }
                output += "$" + name
                index = close + 1
            } else {
                switch next {
                case "n": output += "\n"
                case "t": output += "\t"
                case "\\": output += "\\\\"
                case "$": output += "\\$"
                default: output += "\(next)"
                }
                index += 2
            }
        }
        return output
    }

    /// Eight hexadecimal digits from a text, the same on every run and every machine.
    /// (`Hasher` is seeded afresh by each process, so it cannot name anything.)
    static func fingerprint(_ text: String) -> String {
        var hash: UInt32 = 2_166_136_261
        for byte in text.utf8 {
            hash ^= UInt32(byte)
            hash = hash &* 16_777_619
        }
        let digits = String(hash, radix: 16)
        return String(repeating: "0", count: 8 - digits.count) + digits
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

    /// Renders rules as a file `RuleLoader` reads back unchanged.
    ///
    /// - Parameter header: comment lines for the top of the file, without the leading `#`.
    public static func render(_ rules: [Rule], header: [String] = []) -> String {
        var lines = header.map { $0.isEmpty ? "#" : "# \($0)" }
        if !lines.isEmpty { lines.append("") }
        lines.append(rules.isEmpty ? "rules: []" : "rules:")
        for rule in rules {
            lines.append("  - id: \(quoted(rule.id))")
            if !rule.description.isEmpty {
                lines.append("    description: \(quoted(rule.description))")
            }
            lines.append("    match:")
            lines.append("      regex: \(quoted(rule.match.regex ?? ""))")
            lines.append("    replace: \(quoted(rule.replace))")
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
            .replacingOccurrences(of: "\n", with: "\\n")
            .replacingOccurrences(of: "\t", with: "\\t")
        return "\"\(escaped)\""
    }
}
