import Foundation

/// The character class of a neighbouring character, used by conditions that care about
/// context rather than about a specific character.
public enum ScriptClass: String, Sendable, Codable, Hashable {
    case han
    case latin
    case digit
    case space
    case punctuation
    /// The start or end of the text.
    case boundary

    static func of(_ character: Character?) -> ScriptClass {
        guard let character else { return .boundary }
        if character.isWhitespace { return .space }
        // Han before digit, deliberately. 一二三四五六七八九十百千萬 are Han characters that
        // Swift also reports as numbers, so testing `isNumber` first silently classifies
        // most Chinese numerals as digits and every rule conditioned on Han stops firing
        // next to them. That bug is invisible until a sentence happens to start with 一.
        if let scalar = character.unicodeScalars.first, Self.isHan(scalar) { return .han }
        if character.isNumber { return .digit }
        if character.isLetter { return .latin }
        return .punctuation
    }

    /// Uses the Unicode Ideographic property rather than hand-written code-point ranges.
    ///
    /// Hand-written ranges are a quiet source of wrong behaviour: the obvious
    /// `U+4E00...U+9FFF` misses `〇` (U+3007), all of Extension A such as `㐀`, and every
    /// supplementary-plane character, so a rule conditioned on Han context silently stops
    /// firing next to them. The property is complete by construction and tracks Unicode
    /// updates. It excludes kana, Hangul and the iteration mark `々`, which is what we want.
    private static func isHan(_ scalar: Unicode.Scalar) -> Bool {
        scalar.properties.isIdeographic
    }
}

/// A condition on the text immediately to one side of a match.
public struct NeighbourCondition: Sendable, Codable, Hashable {
    /// The neighbouring character must belong to this class.
    public var script: ScriptClass?
    /// The neighbouring segment must be a dictionary span of this category.
    public var category: String?
    /// The neighbouring segment must be a dictionary span of any category.
    public var anyCategory: Bool?
    /// The text on this side must start or end with this string.
    public var literal: String?

    public init(
        script: ScriptClass? = nil,
        category: String? = nil,
        anyCategory: Bool? = nil,
        literal: String? = nil
    ) {
        self.script = script
        self.category = category
        self.anyCategory = anyCategory
        self.literal = literal
    }
}

/// Everything that must hold for a rule to fire at a given position.
public struct RuleConditions: Sendable, Codable, Hashable {
    public var left: NeighbourCondition?
    public var right: NeighbourCondition?
    /// The match must sit between two dictionary spans that share a category, whichever
    /// category that is.
    ///
    /// No shipped rule uses this any more. The conjunction rule the first acceptance case is
    /// built around did, and it rewrote `跟` between any two places, people or tools once a
    /// person's own dictionary supplied hundreds of same-category terms, so that rule now
    /// names `books` on both sides with `left` and `right` instead. The condition stays for
    /// rule files that want the general form, and because the schema only grows.
    public var betweenSameCategorySpans: Bool?
    /// A regular expression. Where the whole text matches it, the rule applies nowhere.
    ///
    /// For a rule that takes something out and must not take out everything. A clause
    /// that is only a hesitation sound can be dropped from a sentence; an utterance that is
    /// only that sound is an answer, and dropping it would type nothing at all.
    public var unlessWholeText: String?

    public init(
        left: NeighbourCondition? = nil,
        right: NeighbourCondition? = nil,
        betweenSameCategorySpans: Bool? = nil,
        unlessWholeText: String? = nil
    ) {
        self.left = left
        self.right = right
        self.betweenSameCategorySpans = betweenSameCategorySpans
        self.unlessWholeText = unlessWholeText
    }
}

/// What a rule looks for.
public struct RulePattern: Sendable, Codable, Hashable {
    public var literal: String?
    public var regex: String?

    public init(literal: String? = nil, regex: String? = nil) {
        self.literal = literal
        self.regex = regex
    }
}

/// One deterministic post-processing rule, loaded from `rules/*.yaml`.
public struct Rule: Sendable, Codable, Hashable, Identifiable {
    /// Stable identifier. Every edit records it, so the interface can name the rule
    /// responsible and the user can revert that one change. A profile disables a rule from a
    /// lower layer by listing this id under `disable:`.
    public var id: String
    /// For humans, and for the "what changed" view.
    public var description: String
    public var match: RulePattern
    /// The replacement. `$1`-style references are available when `match.regex` is used.
    /// Empty, and not looked at, in a rule that has a `translate`.
    public var replace: String
    /// In place of `replace`: what each character of the match is written as. A character
    /// with no entry here stays as it is.
    ///
    /// For what one replacement cannot say. A code read out digit by digit is ten
    /// characters and each has a figure of its own; a pattern can find the run, and no
    /// template can write it. The keys are single characters, kept as strings because
    /// that is what a rule file holds.
    public var translate: [String: String]?
    public var when: RuleConditions?
    public var enabled: Bool
    /// True for a rule that has to be done before the dictionary looks.
    ///
    /// The dictionary comes first because it outranks the rules, and nearly every rule is
    /// better for coming after it. This is for the one kind that is not: a rule that puts
    /// back together a word the engine wrote in pieces. `Swift U I` is no dictionary's
    /// term and `Swift UI` is, so joined afterwards the word would be right and the term
    /// missed, and found the next time the same text was read. Such a rule sees no
    /// dictionary spans, since there are none yet, and what the dictionary finds in the
    /// text as it was heard is left to the dictionary: `RuleEngine.prepare`.
    public var beforeDictionary: Bool

    public init(
        id: String,
        description: String = "",
        match: RulePattern,
        replace: String,
        translate: [String: String]? = nil,
        when: RuleConditions? = nil,
        enabled: Bool = true,
        beforeDictionary: Bool = false
    ) {
        self.id = id
        self.description = description
        self.match = match
        self.replace = replace
        self.translate = translate
        self.when = when
        self.enabled = enabled
        self.beforeDictionary = beforeDictionary
    }

    // Swift's synthesised decoder does not fall back to a property's default value when the
    // key is absent, so `description` and `enabled` are handled by hand. Without this every
    // rule in every file would have to spell out `enabled: true`.
    private enum CodingKeys: String, CodingKey {
        case id, description, match, replace, translate, when, enabled, beforeDictionary
    }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(String.self, forKey: .id)
        description = try container.decodeIfPresent(String.self, forKey: .description) ?? ""
        match = try container.decode(RulePattern.self, forKey: .match)
        translate = try container.decodeIfPresent([String: String].self, forKey: .translate)
        // One or the other. A rule with a `translate` need not say `replace`; a rule with
        // neither has not said what to write, and is refused as it always was.
        if translate == nil {
            replace = try container.decode(String.self, forKey: .replace)
        } else {
            replace = try container.decodeIfPresent(String.self, forKey: .replace) ?? ""
        }
        when = try container.decodeIfPresent(RuleConditions.self, forKey: .when)
        enabled = try container.decodeIfPresent(Bool.self, forKey: .enabled) ?? true
        beforeDictionary =
            try container.decodeIfPresent(Bool.self, forKey: .beforeDictionary) ?? false
    }
}

extension Rule {
    /// The shipped rule that drops a clause made only of a hesitation sound. It is off
    /// until somebody asks for it, because it removes something that was said.
    public static let hesitationClause = "fillers.hesitation-clause"

    /// The shipped rule that drops 嗯 or 呃 from inside a clause, where the speaker did not
    /// stop and the engine wrote no mark. Off for the reason above, and meant to be asked
    /// for together with it.
    public static let hesitationInside = "fillers.hesitation-inside"

    /// The shipped rule that writes a character once where it was said twice while thinking,
    /// with no stop between: 我會還還要, 去去看. A list of little words, each with what may
    /// stand beside it. Off for the same reason.
    public static let repeatedCharacter = "fillers.repeated-character"

    /// The shipped rule that writes a word once where it was said twice while thinking:
    /// 就是就是就是, 我我不知道. A list of words nobody doubles on purpose. Off for the same
    /// reason.
    public static let repeatedWord = "fillers.repeated-word"

    /// The four above, in the order they run: what is said while thinking and is not part
    /// of the sentence. The Mac's switch asks for them together, and so does the phone.
    public static let fillers = [
        hesitationClause, hesitationInside, repeatedCharacter, repeatedWord,
    ]

    /// The shipped rule that leaves the full stop off the end of what was said. Off until
    /// somebody asks for it, because it is a preference: an engine that ends every hold
    /// of the key with a full stop makes three sentences of a thought said in three holds.
    public static let finalFullStop = "punctuation.final-full-stop"

    /// The shipped rule that writes four or more digits said one by one as figures. Off
    /// until somebody asks for it, because it is a preference: 二零二六 is not wrong.
    public static let spokenDigits = "numbers.spoken-digits"
}

/// One `rules/*.yaml` file.
public struct RuleSet: Sendable, Codable, Hashable {
    public var rules: [Rule]
    /// Identifiers of rules from earlier files to switch off.
    public var disable: [String]
    /// Identifiers of rules from earlier files to switch on: the ones that ship with
    /// `enabled: false` and wait to be asked for.
    public var enable: [String]

    public init(rules: [Rule] = [], disable: [String] = [], enable: [String] = []) {
        self.rules = rules
        self.disable = disable
        self.enable = enable
    }

    private enum CodingKeys: String, CodingKey { case rules, disable, enable }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        rules = try container.decodeIfPresent([Rule].self, forKey: .rules) ?? []
        disable = try container.decodeIfPresent([String].self, forKey: .disable) ?? []
        enable = try container.decodeIfPresent([String].self, forKey: .enable) ?? []
    }

    /// This set with the named rules switched on. A name that is no rule's is ignored:
    /// a setting may outlive the rule it was for.
    public func switchingOn(_ identifiers: some Sequence<String>) -> RuleSet {
        let wanted = Set(identifiers)
        guard !wanted.isEmpty else { return self }
        var copy = self
        copy.rules = rules.map { rule in
            var rule = rule
            if wanted.contains(rule.id) { rule.enabled = true }
            return rule
        }
        return copy
    }

    /// Layers another file on top of this one, in load order.
    ///
    /// A rule with an id that already exists replaces it in place rather than being appended,
    /// so a profile can adjust a default rule without changing where it runs in the sequence.
    /// Order matters for the result, so it must not depend on which file redefined a rule.
    public func merged(with other: RuleSet) -> RuleSet {
        var combined = rules
        for rule in other.rules {
            if let position = combined.firstIndex(where: { $0.id == rule.id }) {
                combined[position] = rule
            } else {
                combined.append(rule)
            }
        }
        // Off wins over on within one file: a file that says both has said "off" last in
        // every sense that matters to somebody whose text is being changed.
        let switchedOn = Set(other.enable)
        let switchedOff = Set(other.disable)
        combined = combined.map { rule in
            var copy = rule
            if switchedOn.contains(rule.id) { copy.enabled = true }
            if switchedOff.contains(rule.id) { copy.enabled = false }
            return copy
        }
        return RuleSet(
            rules: combined, disable: disable + other.disable, enable: enable + other.enable)
    }

    public var active: [Rule] { rules.filter(\.enabled) }
}
