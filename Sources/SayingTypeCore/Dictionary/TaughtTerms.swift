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
        try write(adding(lesson, to: try entries(in: directory)), in: directory)
    }

    private static func write(_ taught: [DictionaryEntry], in directory: URL) throws {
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

    // MARK: - Taking a lesson back

    /// One thing the taught file says, as the person who taught it would say it: this was
    /// written, and that was meant.
    ///
    /// For a list a person reads and takes things out of. A phone has no file to open,
    /// and a wrong lesson changes every sentence after it.
    public struct Kept: Sendable, Hashable, Identifiable {
        /// What was written and should not have been. Nil for a term kept for how it is
        /// spelled and nothing else: no other word turns into it.
        public let heard: String?
        /// What is written instead.
        public let meant: String

        public init(heard: String?, meant: String) {
            self.heard = heard
            self.meant = meant
        }

        public var id: String { "\(heard ?? "")\u{0}\(meant)" }
    }

    /// What the entries say, a line for each word, in the order of the file.
    public static func kept(in entries: [DictionaryEntry]) -> [Kept] {
        entries.flatMap { entry in
            entry.aliases.isEmpty
                ? [Kept(heard: nil, meant: entry.canonical)]
                : entry.aliases.map { Kept(heard: $0, meant: entry.canonical) }
        }
    }

    /// Takes one lesson out of what has been taught, and nothing else.
    ///
    /// Only the word asked for goes: a term taught two words keeps the other. A term left
    /// with no word is dropped, as `adding` drops one. **That is also the one thing lost
    /// that was not asked for**: a term taught for its capitals and then for a word is one
    /// entry with one alias, nothing in the file says the capitals were a lesson of their
    /// own, and taking the word out takes the entry. Keeping every such entry would leave
    /// a line behind each time an English term was taken out, which is the common case.
    public static func removing(
        _ lesson: Kept, from entries: [DictionaryEntry]
    ) -> [DictionaryEntry] {
        var left: [DictionaryEntry] = []
        for var entry in entries {
            guard entry.canonical == lesson.meant else {
                left.append(entry)
                continue
            }
            guard let heard = lesson.heard else {
                // The spelling alone. An entry with a word of its own is not that lesson.
                if !entry.aliases.isEmpty { left.append(entry) }
                continue
            }
            guard entry.aliases.contains(heard) else {
                left.append(entry)
                continue
            }
            entry.aliases.removeAll { $0 == heard }
            if !entry.aliases.isEmpty { left.append(entry) }
        }
        return left
    }

    /// Takes one lesson out of the file.
    ///
    /// This is the only thing here that removes from a file of a person's, so it is held
    /// to what `add` does and no more: the taught file and no other, written whole from
    /// its entries, so every other lesson's lines are as they were. A lesson that is not
    /// there writes nothing, and neither does a folder with no taught file in it.
    ///
    /// - Returns: whether there was such a lesson.
    /// - Throws: `WriteError` when the file that is there cannot be read; it is left as
    ///   it is.
    @discardableResult
    public static func remove(_ lesson: Kept, in directory: URL) throws -> Bool {
        let before = try entries(in: directory)
        let after = removing(lesson, from: before)
        guard after != before else { return false }
        try write(after, in: directory)
        return true
    }

    /// The file as text, which `DictionaryLoader` reads back as the same entries.
    public static func render(_ entries: [DictionaryEntry]) -> String {
        var lines = [
            "# Written by SayingType: the words you taught it, in the app or with",
            "# `sayingtype teach`.",
            "# It is read after every other file here, so what it says is what happens.",
            "# You may delete an entry or an alias. Comments are not kept: the app writes",
            "# the whole file again each time a word is added or taken out.",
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

extension TaughtTerms {
    /// What trying a lesson on a sentence found, before anything is kept.
    public enum Trial: Sendable, Equatable {
        case refused(Refusal)
        /// The lesson as it would be kept, and the sentence as it would then be written
        /// when that is not how it is written now.
        case ready(Lesson, sentence: String?)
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

    /// Says what teaching a word would do to a sentence, without teaching it.
    ///
    /// The sentence is run again from what the engine wrote, once as things are and once
    /// with the lesson, and the two are compared. Comparing with what was written at the
    /// time would also show every word taught since.
    ///
    /// - Parameter recognised: what the engine wrote for the sentence.
    public func trial(heard: String, meant: String, on recognised: String) -> TaughtTerms.Trial {
        switch TaughtTerms.lesson(heard: heard, meant: meant, knowing: resolver.dictionary) {
        case .failure(let refusal):
            return .refused(refusal)
        case .success(let lesson):
            guard let now = try? run(recognised).rendered,
                let then = try? taught(lesson).run(recognised).rendered
            else { return .ready(lesson, sentence: nil) }
            return .ready(lesson, sentence: then == now ? nil : then)
        }
    }
}
