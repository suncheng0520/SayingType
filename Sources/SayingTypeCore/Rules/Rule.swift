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

    public init(
        left: NeighbourCondition? = nil,
        right: NeighbourCondition? = nil,
        betweenSameCategorySpans: Bool? = nil
    ) {
        self.left = left
        self.right = right
        self.betweenSameCategorySpans = betweenSameCategorySpans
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
    public var replace: String
    public var when: RuleConditions?
    public var enabled: Bool

    public init(
        id: String,
        description: String = "",
        match: RulePattern,
        replace: String,
        when: RuleConditions? = nil,
        enabled: Bool = true
    ) {
        self.id = id
        self.description = description
        self.match = match
        self.replace = replace
        self.when = when
        self.enabled = enabled
    }

    // Swift's synthesised decoder does not fall back to a property's default value when the
    // key is absent, so `description` and `enabled` are handled by hand. Without this every
    // rule in every file would have to spell out `enabled: true`.
    private enum CodingKeys: String, CodingKey {
        case id, description, match, replace, when, enabled
    }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(String.self, forKey: .id)
        description = try container.decodeIfPresent(String.self, forKey: .description) ?? ""
        match = try container.decode(RulePattern.self, forKey: .match)
        replace = try container.decode(String.self, forKey: .replace)
        when = try container.decodeIfPresent(RuleConditions.self, forKey: .when)
        enabled = try container.decodeIfPresent(Bool.self, forKey: .enabled) ?? true
    }
}

/// One `rules/*.yaml` file.
public struct RuleSet: Sendable, Codable, Hashable {
    public var rules: [Rule]
    /// Identifiers of rules from earlier files to switch off.
    public var disable: [String]

    public init(rules: [Rule] = [], disable: [String] = []) {
        self.rules = rules
        self.disable = disable
    }

    private enum CodingKeys: String, CodingKey { case rules, disable }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        rules = try container.decodeIfPresent([Rule].self, forKey: .rules) ?? []
        disable = try container.decodeIfPresent([String].self, forKey: .disable) ?? []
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
        let switchedOff = Set(other.disable)
        combined = combined.map { rule in
            var copy = rule
            if switchedOff.contains(rule.id) { copy.enabled = false }
            return copy
        }
        return RuleSet(rules: combined, disable: disable + other.disable)
    }

    public var active: [Rule] { rules.filter(\.enabled) }
}
