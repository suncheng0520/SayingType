import Foundation

/// Which layer of the pipeline produced a piece of text.
///
/// The cases are declared in pipeline order. Authority is a separate thing and deliberately
/// does not follow it: a layer that runs later does not thereby earn the right to overwrite
/// what an earlier one decided. Comparing two layers compares their authority.
public enum Layer: String, Sendable, Codable, CaseIterable, Comparable {
    /// Straight from speech recognition, unmodified.
    case asr
    /// Script normalisation, such as Simplified to Traditional conversion.
    case script
    /// A dictionary substitution.
    case dictionary
    /// A rule from `rules/*.yaml`.
    case rule
    /// Polish mode only.
    case llm

    /// How much right this layer has to text another layer produced. Higher wins.
    ///
    /// This encodes "Dictionary > Rule Engine > LLM". Recognised text and script-normalised
    /// text sit at the bottom because they are the raw material every other layer works on.
    /// A deterministic layer outranks a probabilistic one because its decisions can be
    /// explained, reverted precisely and unit-tested, which is the whole argument for the
    /// priority order.
    public var authority: Int {
        switch self {
        case .asr: 0
        case .script: 1
        case .llm: 2
        case .rule: 3
        case .dictionary: 4
        }
    }

    public static func < (lhs: Layer, rhs: Layer) -> Bool {
        lhs.authority < rhs.authority
    }
}

/// How sure the system is that a change was correct.
///
/// This decides whether an edit is written into the user's text or merely offered. Phonetic
/// similarity was measured not to separate the cases that must be fixed from the cases that
/// must be left alone, so certainty cannot be reduced to one number with one threshold.
/// See `docs/measurements.md`.
public enum Certainty: Sendable, Codable, Hashable {
    /// A verbatim alias hit, or a rule whose condition matched exactly. Applied silently.
    case exact
    /// A pronunciation match that cleared every guard. Applied, and shown to the user.
    case phonetic(score: Double)
    /// Below the bar for silent application. Offered as a suggestion, never written.
    case suggested(score: Double)

    /// Whether an edit with this certainty may be written into the user's text.
    public var isSilentlyApplicable: Bool {
        switch self {
        case .exact, .phonetic: true
        case .suggested: false
        }
    }
}

/// The provenance of one change, recorded so that the interface can explain it and the user
/// can revert it on its own without undoing anything else.
public struct Edit: Sendable, Codable, Hashable {
    /// The text that was there before this edit.
    public var original: String
    public var layer: Layer
    /// Dictionary category such as `books` or `people`. Nil outside the dictionary layer.
    public var category: String?
    /// Identifier of the rule responsible, for explanation and selective revert.
    public var ruleID: String?
    public var certainty: Certainty

    public init(
        original: String = "",
        layer: Layer,
        category: String? = nil,
        ruleID: String? = nil,
        certainty: Certainty = .exact
    ) {
        self.original = original
        self.layer = layer
        self.category = category
        self.ruleID = ruleID
        self.certainty = certainty
    }
}
