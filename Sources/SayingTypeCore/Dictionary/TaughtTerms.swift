import Foundation

/// The words a person has taught the app from its own window: "it wrote this, and I meant
/// that".
///
/// They are kept in one file in the person's own dictionary folder, which the app writes
/// and nothing else has to. A file the person keeps by hand is theirs, with their comments
/// and their order, and is never rewritten from here.
///
/// `DictionaryLoader` reads the file last, after every other in the folder. A later file
/// wins, and what somebody has just said in the window has to be what happens in the next
/// sentence, whatever an older file says about the same word.
///
/// Every entry in it extends: it adds an alias to a term and leaves the term's category,
/// conditions and other aliases with whoever declared it. A lesson about a word nobody
/// has declared makes an ordinary entry.
public enum TaughtTerms {

    public static let fileName = "added-in-app.yaml"
    public static let category = "taught"

    /// One thing taught, checked and ready to keep.
    public struct Lesson: Sendable, Equatable {
        /// What was written and should not have been.
        public let heard: String
        /// What is written from now on. Where the dictionary already had a spelling for
        /// the word the person gave, it is the dictionary's.
        public let meant: String

        /// True when the two differ only in their capitals. An English term is matched
        /// whatever its capitals, so there is no alias to add: the term itself is the
        /// lesson.
        var isSpellingOnly: Bool { heard.lowercased() == meant.lowercased() }

        var entry: DictionaryEntry {
            DictionaryEntry(
                canonical: meant, aliases: isSpellingOnly ? [] : [heard],
                category: TaughtTerms.category, extends: true)
        }
    }

    /// Why a lesson cannot be taken as it stands.
    public enum Refusal: Error, Equatable, Sendable, CustomStringConvertible {
        case nothingHeard
        case nothingMeant
        /// Both sides are the same, so there is nothing to teach.
        case same
        /// One character replaced everywhere is a different word in most of the places it
        /// appears. That is a rule's work, which can name the company it is wrong in.
        case tooShort
        /// What was heard is how the dictionary writes a term. Teaching it as a mistake
        /// would leave that term's aliases writing a word that the next pass changes
        /// again: two passes, two answers. Changing how a term is written is done where
        /// the term is declared.
        case isATerm(String)
        /// The dictionary already turns the one into the other.
        case alreadyKnown(String)

        public var description: String {
            switch self {
            case .nothingHeard: "nothing was given as what was written"
            case .nothingMeant: "nothing was given as what was meant"
            case .same: "both are the same, so there is nothing to teach"
            case .tooShort:
                "one character would be replaced wherever it appears; write a rule for it"
            case .isATerm(let term):
                "\(term) is how the dictionary writes a term; change it where it is declared"
            case .alreadyKnown(let term):
                "the dictionary already writes that as \(term)"
            }
        }
    }

    public enum WriteError: Error, CustomStringConvertible {
        /// The file is there and cannot be read. It is not written over: whatever is in
        /// it was taught, and is not this function's to throw away.
        case unreadable(URL, detail: String)

        public var description: String {
            switch self {
            case .unreadable(let url, let detail):
                "\(url.lastPathComponent) cannot be read, so nothing was added to it: \(detail)"
            }
        }
    }

    private static func tidy(_ text: String) -> String {
        text.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// Checks what a person typed against what the dictionary already says.
    ///
    /// The word they meant is looked up first. If the dictionary knows it, as a term or as
    /// one of a term's aliases, the lesson is about that term and takes its spelling: a
    /// word taught as 奧德賽 when the dictionary writes 《奧德賽》 would otherwise make a
    /// second term beside the first, and the same book would be written two ways
    /// depending on how it was misheard.
    public static func lesson(
        heard: String, meant: String, knowing dictionary: TermDictionary = TermDictionary()
    ) -> Result<Lesson, Refusal> {
        let heard = tidy(heard)
        let typed = tidy(meant)
        if heard.isEmpty { return .failure(.nothingHeard) }
        if typed.isEmpty { return .failure(.nothingMeant) }
        if heard == typed { return .failure(.same) }
        if heard.count < 2 { return .failure(.tooShort) }

        let meant = dictionary.entry(for: typed)?.canonical ?? typed
        if let term = dictionary.entry(for: heard) {
            let isItsSpelling = term.canonical.lowercased() == heard.lowercased()
            if isItsSpelling, typed.lowercased() != heard.lowercased() {
                return .failure(.isATerm(term.canonical))
            }
            if term.canonical == meant { return .failure(.alreadyKnown(meant)) }
        }
        if heard == meant { return .failure(.alreadyKnown(meant)) }
        return .success(Lesson(heard: heard, meant: meant))
    }

    public static func file(in directory: URL) -> URL {
        directory.appendingPathComponent(fileName)
    }

    /// What has been taught so far. Nothing, when nothing has.
    public static func entries(in directory: URL) throws -> [DictionaryEntry] {
        let url = file(in: directory)
        guard FileManager.default.fileExists(atPath: url.path) else { return [] }
        do {
            return try DictionaryLoader.load(contentsOf: url).entries
        } catch {
            throw WriteError.unreadable(url, detail: "\(error)")
        }
    }

    /// Adds one lesson to what has been taught.
    ///
    /// A word taught twice is the later lesson: it stops being an alias of whatever it
    /// was taught as before.
    public static func adding(
        _ lesson: Lesson, to entries: [DictionaryEntry]
    ) -> [DictionaryEntry] {
        let heard = lesson.heard.lowercased()
        var kept: [DictionaryEntry] = []
        for var entry in entries {
            let had = entry.aliases.count
            entry.aliases.removeAll { $0.lowercased() == heard }
            // A term whose only lesson was this word has nothing left to say.
            if had > 0, entry.aliases.isEmpty, entry.canonical != lesson.meant { continue }
            kept.append(entry)
        }
        if let position = kept.firstIndex(where: { $0.canonical == lesson.meant }) {
            if !lesson.isSpellingOnly { kept[position].aliases.append(lesson.heard) }
        } else {
            kept.append(lesson.entry)
        }
        return kept
    }

    /// Keeps one lesson: writes the file, readable by its owner alone.
    ///
    /// - Throws: `WriteError` when the file that is there cannot be read.
    public static func add(_ lesson: Lesson, in directory: URL) throws {
        let taught = adding(lesson, to: try entries(in: directory))
        let manager = FileManager.default
        if !manager.fileExists(atPath: directory.path) {
            try manager.createDirectory(
                at: directory, withIntermediateDirectories: true,
                attributes: [.posixPermissions: 0o700])
        }
        let url = file(in: directory)
        try render(taught).write(to: url, atomically: true, encoding: .utf8)
        try manager.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
    }

    /// The file as text, which `DictionaryLoader` reads back as the same entries.
    public static func render(_ entries: [DictionaryEntry]) -> String {
        var lines = [
            "# Written by SayingType: the words you taught it, in its history window or with",
            "# `sayingtype teach`.",
            "# It is read after every other file here, so what it says is what happens.",
            "# You may delete an entry or an alias. Comments are not kept: the app writes",
            "# the whole file again each time a word is added.",
            "",
        ]
        lines.append(entries.isEmpty ? "\(quoted(category)): []" : "\(quoted(category)):")
        for entry in entries {
            lines.append("  - canonical: \(quoted(entry.canonical))")
            lines.append("    aliases: [\(entry.aliases.map(quoted).joined(separator: ", "))]")
            lines.append("    extends: true")
        }
        return lines.joined(separator: "\n") + "\n"
    }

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

extension Pipeline {
    /// This pipeline with one more thing taught, for showing what a lesson would do to a
    /// sentence before the lesson is kept.
    public func taught(_ lesson: TaughtTerms.Lesson) -> Pipeline {
        var dictionary = resolver.dictionary
        dictionary.merge(TermDictionary(entries: [lesson.entry]))
        return Pipeline(
            mode: mode, normalizer: normalizer,
            resolver: DictionaryResolver(dictionary: dictionary, phonetics: resolver.phonetics),
            ruleEngine: ruleEngine, problems: problems)
    }
}
