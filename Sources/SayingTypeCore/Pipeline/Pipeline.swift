import Foundation

/// How much the pipeline is allowed to change.
public enum Mode: String, Sendable, Codable, CaseIterable {
    /// Recognition plus script normalisation, and nothing else.
    case raw
    /// Adds the dictionary and the rule engine. Deterministic, offline, and never calls a
    /// language model. This is the product.
    case correct
    /// Adds a local language model. Probabilistic, and guarded.
    case polish

    public var usesDictionary: Bool { self != .raw }
    var usesRules: Bool { self != .raw }
    var usesLanguageModel: Bool { self == .polish }
}

/// The text half of the pipeline: everything between recognition and the cursor.
///
/// Deliberately free of audio, AppKit and WhisperKit, so the whole thing runs under
/// `swift test` with no permissions, no model download and no network. The app and the CLI
/// are thin shells around this.
public struct Pipeline: Sendable {
    public let mode: Mode
    public let normalizer: ScriptNormalizer
    public let resolver: DictionaryResolver
    public let ruleEngine: RuleEngine
    /// The person's own files this pipeline was built without, for whoever built it to
    /// show. It works without them; it does not do what those files asked.
    public let problems: [PersonalFileProblem]

    public init(
        mode: Mode,
        normalizer: ScriptNormalizer = ScriptNormalizer(),
        resolver: DictionaryResolver,
        ruleEngine: RuleEngine,
        problems: [PersonalFileProblem] = []
    ) {
        self.mode = mode
        self.normalizer = normalizer
        self.resolver = resolver
        self.ruleEngine = ruleEngine
        self.problems = problems
    }

    /// Runs the stages in their fixed order.
    ///
    /// Script normalisation comes first because the dictionaries and rules are written in
    /// Traditional Chinese only, and recognition mixes Simplified characters in. The
    /// dictionary comes before the rules because it outranks them, and because rules need
    /// its spans to make structural decisions.
    public func run(_ input: AnnotatedText) throws -> AnnotatedText {
        var text = try normalizer.normalize(input)
        if mode.usesDictionary {
            text = try resolver.resolve(text)
        }
        if mode.usesRules {
            text = try ruleEngine.apply(text)
        }
        // Polish mode's language model stage is not built yet. When it is, it goes here,
        // and its output is discarded unless every dictionary span survived it verbatim.
        text.coalesce()
        return text
    }

    public func run(_ raw: String) throws -> AnnotatedText {
        try run(AnnotatedText(raw: raw))
    }

    /// What was heard, for a person to hold against what was written: the engine's words
    /// in Traditional, with nothing in them put right. Nil when there is nothing to
    /// compare.
    ///
    /// The engine's own text will not do. Qwen3-ASR writes Simplified, which differs from
    /// the result in every sentence, and so does a full stop left off the end where a
    /// person asked for that. The name the dictionary put right would be lost among them.
    public func heard(_ raw: String, asWritten written: String) -> String? {
        let heard = (try? normalizer.normalize(raw).rendered) ?? raw
        return heard == written || heard == written + "。" ? nil : heard
    }

    /// Loads a pipeline from the repository's own `dictionary/` and `rules/` directories.
    /// - Parameter phonetics: whether pronunciation matching runs at all.
    ///   On by default, because the real control is per entry: an entry has to declare
    ///   `match: phonetic` to be reachable by sound, and a silent substitution then still
    ///   has to clear every guard in `PhoneticMatcher.decide`. Anything that does not clear
    ///   them becomes a suggestion rather than an edit. Turning this off removes the
    ///   suggestions too, which is why it is not the default.
    /// - Parameter userDictionaryDirectory: one person's own dictionaries, merged last so
    ///   that they win over the shipped ones. Nil, the default, loads none, which is what
    ///   keeps tests and fixtures independent of whoever happens to run them. A directory
    ///   that does not exist is not an error: most people will not have one.
    /// - Parameter userRuleDirectory: one person's own rules, every file of which runs
    ///   after the shipped rules whatever the profile. They come after because they are
    ///   written against text as the shipped rules leave it, with its punctuation settled,
    ///   and because a file here may switch a shipped rule off. Nil loads none. A file in
    ///   it that cannot be used is left out and named in `problems`.
    /// - Parameter enabledRules: shipped rules to switch on, by identifier: the ones that
    ///   wait to be asked for, as a setting asks. Done before the person's own files are
    ///   read, so that a file of theirs which switches the rule off still has the last
    ///   word.
    public static func load(
        mode: Mode,
        profile: String,
        dictionaries: [String],
        dictionaryDirectory: URL,
        ruleDirectory: URL,
        userDictionaryDirectory: URL? = nil,
        userRuleDirectory: URL? = nil,
        enabledRules: [String] = [],
        phonetics: Bool = true
    ) throws -> Pipeline {
        var dictionary =
            dictionaries.isEmpty
            ? try DictionaryLoader.loadDirectory(dictionaryDirectory)
            : try DictionaryLoader.load(names: dictionaries, in: dictionaryDirectory)
        var problems: [PersonalFileProblem] = []
        if let userDictionaryDirectory {
            let personal = DictionaryLoader.loadPersonal(in: userDictionaryDirectory)
            dictionary.merge(personal.dictionary)
            problems += personal.problems
        }
        var rules = try RuleLoader.load(profile: profile, in: ruleDirectory)
            .switchingOn(enabledRules)
        if let userRuleDirectory {
            let personal = RuleLoader.loadPersonal(in: userRuleDirectory)
            rules = rules.merged(with: personal.rules)
            problems += personal.problems
        }
        return Pipeline(
            mode: mode,
            resolver: DictionaryResolver(
                dictionary: dictionary,
                phonetics: phonetics ? PhoneticMatcher() : nil
            ),
            ruleEngine: RuleEngine(ruleSet: rules),
            problems: problems
        )
    }
}
