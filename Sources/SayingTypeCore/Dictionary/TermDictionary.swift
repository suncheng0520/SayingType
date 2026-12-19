import Foundation

/// How aggressively an entry may be matched.
///
/// This lives on the entry rather than in a global setting because the right answer differs
/// per term. `杜斯妥也夫斯基` is distinctive enough to match by sound safely. `鼠疫` is two
/// syllables and sits next to the common words `數億` and `樹葉`, so matching it by sound
/// would silently change what the user said. See `docs/measurements.md`.
public enum MatchPolicy: String, Sendable, Codable, Hashable {
    /// Substitute only on a verbatim alias hit.
    case exact
    /// Also allow a pronunciation match, subject to the resolver's guards.
    case phonetic
}

/// One term the user wants written a particular way.
public struct DictionaryEntry: Sendable, Hashable, Codable {
    /// What gets written.
    public var canonical: String
    /// What the user might say, or what recognition might hear.
    public var aliases: [String]
    public var match: MatchPolicy
    /// Strings that must not immediately follow, or the entry does not apply.
    ///
    /// Needed because a term can be a prefix of an unrelated word. `荒謬` as Camus's named
    /// concept takes corner brackets, but `荒謬感` is an ordinary noun and `這種「荒謬」感`
    /// is wrong. The system's own Chinese segmenter does not help here: it splits `荒謬感`
    /// into `荒謬` and `感`, so from its point of view the term really is there.
    public var notFollowedBy: [String]
    /// Strings that must not immediately precede.
    public var notPrecededBy: [String]
    /// Free text for humans. Never used for matching.
    public var note: String?
    /// The file's top-level key. Becomes the span category that rules match on.
    public var category: String
    /// True when the entry only adds its aliases to a term declared somewhere else.
    ///
    /// Declaring a term again replaces it, which is how a person overrules a shipped
    /// entry. It is the wrong thing for "this, too, is how that term gets misheard": the
    /// one new alias would have to come with a copy of everything the term already had,
    /// its category, its conditions and every other alias, and the copy would then hide
    /// whatever the original gained later. An entry that extends leaves all of that where
    /// it is and brings only its aliases. Where there is no such term, it is an ordinary
    /// entry.
    public var extends: Bool

    public init(
        canonical: String,
        aliases: [String] = [],
        match: MatchPolicy = .exact,
        notFollowedBy: [String] = [],
        notPrecededBy: [String] = [],
        note: String? = nil,
        category: String,
        extends: Bool = false
    ) {
        self.canonical = canonical
        self.aliases = aliases
        self.match = match
        self.notFollowedBy = notFollowedBy
        self.notPrecededBy = notPrecededBy
        self.note = note
        self.category = category
        self.extends = extends
    }

    /// Whether the entry may apply to a match at `range` within `characters`.
    public func fits(range: Range<Int>, in characters: [Character]) -> Bool {
        if !notFollowedBy.isEmpty {
            let tail = String(characters[range.upperBound...])
            if notFollowedBy.contains(where: { !$0.isEmpty && tail.hasPrefix($0) }) {
                return false
            }
        }
        if !notPrecededBy.isEmpty {
            let head = String(characters[..<range.lowerBound])
            if notPrecededBy.contains(where: { !$0.isEmpty && head.hasSuffix($0) }) {
                return false
            }
        }
        return true
    }

    /// Enclosing marks a canonical form may carry, which nobody pronounces.
    static let enclosingMarks: Set<Character> = [
        "\u{300A}", "\u{300B}",  // 《 》
        "\u{300C}", "\u{300D}",  // 「 」
        "\u{300E}", "\u{300F}",  // 『 』
        "\u{3010}", "\u{3011}",  // 【 】
        "\u{3008}", "\u{3009}",  // 〈 〉
        "\u{FF08}", "\u{FF09}",  // （ ）
        "\"", "'",
    ]

    /// How the term is said out loud, which is what the decoder prompt should contain.
    ///
    /// The canonical form is a written form: `《奧德賽》` carries brackets that nobody
    /// pronounces. Putting those into the prompt teaches the model to emit brackets, and it
    /// emits them inconsistently. A measured run produced `跟「異鄉人」有點不同`, mixing
    /// the concept brackets into a book title, and the dictionary then wrapped the result
    /// again to give `「《異鄉人》」`. Sending the spoken form keeps recognition to words and
    /// leaves every formatting decision with the layer that owns it.
    public var spokenForm: String {
        let stripped = String(canonical.filter { !Self.enclosingMarks.contains($0) })
        if !stripped.isEmpty { return stripped }
        return aliases.first ?? canonical
    }

    /// Everything that should resolve to `canonical`, including `canonical` itself.
    ///
    /// Including the canonical form is what makes resolution idempotent. `《奧德賽》`
    /// contains `奧德賽`, so without it a second pass would produce `《《奧德賽》》`.
    /// Because the resolver takes the longest match at each position, the canonical form is
    /// consumed first and the alias nested inside it is never examined.
    public var matchableForms: [String] {
        aliases.contains(canonical) ? aliases : [canonical] + aliases
    }
}

/// A merged set of dictionaries, ready for matching.
public struct TermDictionary: Sendable {
    public private(set) var entries: [DictionaryEntry]

    /// Lowercased form to entry, so that Latin aliases match regardless of case.
    private var index: [String: DictionaryEntry]
    private var longestForm: Int

    public init(entries: [DictionaryEntry] = []) {
        self.entries = []
        index = [:]
        longestForm = 0
        // As they are, but for one that extends a term listed before it.
        for entry in entries where !extend(with: entry) {
            self.entries.append(entry)
        }
        rebuildIndex()
    }

    /// Gives an extending entry's aliases to the term it names, and says whether there
    /// was one.
    ///
    /// The term moves to the end with its new aliases, as a term declared again does:
    /// position is precedence, and what was said last has to be last. It keeps its
    /// category, its conditions and its policy; only the aliases grow. When the same
    /// spelling is a term in two categories, it is the later one, which is the one the
    /// spelling resolves to.
    private mutating func extend(with entry: DictionaryEntry) -> Bool {
        guard entry.extends,
            let position = entries.lastIndex(where: { $0.canonical == entry.canonical })
        else { return false }
        var term = entries.remove(at: position)
        for alias in entry.aliases where !term.aliases.contains(alias) {
            term.aliases.append(alias)
        }
        entries.append(term)
        return true
    }

    /// Merges another set on top of this one. Later entries win, which is what gives
    /// `global.yaml` then topic files then `projects/` their precedence order.
    ///
    /// An entry declared again moves to the end with the rest of the later set. It used to
    /// be replaced where it stood, which kept the precedence of the entry it replaced: a
    /// title declared with brackets in the shipped dictionary, bare in a person's imported
    /// file and with brackets again in their own file came out bare, because the last
    /// declaration was filed at the position of the first and the one in between outranked
    /// it. Position is precedence here, so the last word has to be last.
    public mutating func merge(_ other: TermDictionary) {
        for entry in other.entries where !extend(with: entry) {
            entries.removeAll {
                $0.canonical == entry.canonical && $0.category == entry.category
            }
            entries.append(entry)
        }
        rebuildIndex()
    }

    private mutating func rebuildIndex() {
        index = [:]
        longestForm = 0
        for entry in entries {
            for form in entry.matchableForms where !form.isEmpty {
                index[Self.key(form)] = entry
                longestForm = max(longestForm, form.count)
            }
        }

        // The dictionary never sees a form as it was written here. It sees it after script
        // conversion, and what conversion leaves depends on the script the engine wrote
        // the form in and on the sentence around it. A term written `后里` arrives as
        // `后里` out of a Traditional sentence and as `後里` out of a Simplified one, and
        // an alias containing 天后 may arrive containing 天後. Measured on a real import,
        // before conversion left Traditional text alone: one of 84 corrections never
        // applied, and a canonical term changed on the second pass through the pipeline.
        //
        // So each form is also indexed every way conversion can leave it. A form somebody
        // wrote always outranks one derived this way, whichever entry it belongs to.
        let written = Set(index.keys)
        let normalizer = ScriptNormalizer()
        for entry in entries {
            for form in entry.matchableForms where !form.isEmpty {
                for converted in normalizer.spellings(of: form).sorted()
                where converted != form && !written.contains(Self.key(converted)) {
                    index[Self.key(converted)] = entry
                    longestForm = max(longestForm, converted.count)
                }
            }
        }
    }

    private static func key(_ form: String) -> String {
        form.lowercased()
    }

    /// The longest matchable form, which bounds how far the resolver looks ahead.
    public var maximumFormLength: Int { longestForm }

    /// The entry a run of text resolves to, if any.
    public func entry(for form: String) -> DictionaryEntry? {
        index[Self.key(form)]
    }

    public var isEmpty: Bool { entries.isEmpty }

    public var categories: Set<String> { Set(entries.map(\.category)) }
}
