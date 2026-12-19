import Foundation

/// Converts Simplified Chinese to Traditional, and leaves alone what is already Traditional.
///
/// This is not optional tidying. One engine writes Simplified throughout, and the other,
/// which writes Traditional, has been seen to mix Simplified characters in (`也試過` came
/// back as `也是过`, and `奧德賽` as `奥德塞`). The dictionaries and rules are written in
/// Traditional only, so anything downstream of this stage can assume Traditional and stop
/// worrying about it.
///
/// The conversion is ICU's, reached through `CFStringTransform`, which costs no
/// dependency. Left to itself it does three things wrong, and each was measured
/// (`docs/measurements.md` sections 22, 31 and 33).
///
/// **It rewrites text that was already Traditional.** Its rules for the characters that
/// are words in both scripts are keyed on Simplified neighbours: 干扰 is known to be 干擾,
/// but 干擾, already written with its Traditional 擾, matches nothing and falls to the
/// default for 干 alone, which is 乾. Of 726 everyday words written the way Taiwan writes
/// them, 128 came back changed: 乾擾, 輓回, 天後, 徬彿, 淋灕. So the text is asked first
/// which script it is in. A clause with more characters that exist only in Traditional
/// than characters that exist only in Simplified is Traditional, and there only the
/// characters that exist only in Simplified are converted. Nothing else is touched.
///
/// **Some of what it writes is not what Taiwan writes**, whatever the text was: 沈默 for
/// 沉默, 傢具 for 家具, 像片 for 相片. `ConversionGuards` lists those, and a change that
/// a guard objects to is not made.
///
/// **Where it has no rule for a word, it writes one spelling for the character.** A
/// Simplified 复 is 復 or 複, and ICU writes 重復 for 重复. `PhraseTable` holds OpenCC's
/// phrases, and in a clause that is Simplified the table's spelling of a phrase is laid
/// over ICU's. The table is not believed entirely, because it has faults of its own:
/// `ConversionGuards.prefersSystem` says where ICU's spelling stands, and where another
/// phrase of the table over the same character agrees with ICU, ICU's stands too. Text
/// that is Traditional is never looked up.
///
/// Every character of the result is the character that was given, the one ICU offered
/// for it, or the one the table writes for a phrase it is in. Nothing is invented here.
/// The script is converted and not the vocabulary: mainland wording such as `軟件`,
/// `網絡` and `視頻` comes back as it was said. Taiwan wording is left to the dictionary
/// layer, where it is structurally just alias-to-canonical mapping.
public struct ScriptNormalizer: Sendable {

    public enum Direction: Sendable {
        case simplifiedToTraditional
        case traditionalToSimplified

        var transformIdentifier: String {
            switch self {
            case .simplifiedToTraditional: "Simplified-Traditional"
            case .traditionalToSimplified: "Traditional-Simplified"
            }
        }
    }

    /// What a run of text is written in, judged from its own characters.
    enum Script: Sendable {
        case simplified
        case traditional
    }

    public let direction: Direction
    /// The phrases whose Traditional spelling the system's conversion does not know.
    /// Nil converts by the system's rules alone.
    public let phrases: PhraseTable?

    public init(
        direction: Direction = .simplifiedToTraditional, phrases: PhraseTable? = .shipped
    ) {
        self.direction = direction
        self.phrases = phrases
    }

    /// Converts a string, or returns it unchanged if the transform is unavailable.
    public func convert(_ input: String) -> String {
        guard !input.isEmpty else { return input }
        switch direction {
        case .traditionalToSimplified:
            return Self.transform(input, direction.transformIdentifier)
        case .simplifiedToTraditional:
            return Self.traditional(from: input, assuming: nil, phrases: phrases)
        }
    }

    /// Every way a term can be spelled once conversion has been through it.
    ///
    /// The dictionary never sees a term as it was written in the dictionary. It sees what
    /// this stage left of what the engine wrote, and that depends on the script the engine
    /// wrote it in and on the script of the sentence around it. A term written `后里` in
    /// the dictionary arrives as `后里` from a sentence taken for Traditional, and as
    /// `後里` from one taken for Simplified. So the dictionary indexes a term under each
    /// of these.
    public func spellings(of term: String) -> Set<String> {
        guard direction == .simplifiedToTraditional else { return [convert(term)] }
        let simplified = Self.transform(term, Direction.traditionalToSimplified.transformIdentifier)
        return [
            convert(term),
            Self.traditional(from: term, assuming: .simplified, phrases: phrases),
            convert(simplified),
            Self.traditional(from: simplified, assuming: .simplified, phrases: phrases),
        ]
    }

    // MARK: - Simplified to Traditional

    /// - Parameters:
    ///   - forced: Takes every clause to be in this script, whatever it looks like.
    ///   - phrases: The table to ask before the system, where the text is Simplified.
    static func traditional(
        from input: String, assuming forced: Script?, phrases: PhraseTable?
    ) -> String {
        let source = Array(input)
        var offered = Array(transform(input, Direction.simplifiedToTraditional.transformIdentifier))
        // With no table, what ICU would not change is not changed.
        guard phrases != nil || offered != source else { return input }
        // ICU has not been seen to change the length of Chinese text. If it ever does,
        // nothing here can be lined up, and its answer is taken whole, as it used to be.
        guard offered.count == source.count else { return String(offered) }

        // A character that the opposite conversion would change exists only in Traditional.
        let folded = Array(transform(input, Direction.traditionalToSimplified.transformIdentifier))
        let isTraditionalOnly: [Bool] =
            folded.count == source.count
            ? source.indices.map { folded[$0] != source[$0] }
            : source.map { transform(String($0), "Traditional-Simplified") != String($0) }

        var simplifiedOnly: [Character: Bool] = [:]
        func isSimplifiedOnly(_ character: Character) -> Bool {
            if let known = simplifiedOnly[character] { return known }
            let answer = Self.isSimplifiedOnly(character)
            simplifiedOnly[character] = answer
            return answer
        }

        let scripts = Self.scripts(
            of: source,
            simplifiedEvidence: Set(
                source.indices.filter { offered[$0] != source[$0] && isSimplifiedOnly(source[$0]) }),
            traditionalEvidence: isTraditionalOnly,
            forced: forced)

        // Where the table knows the phrase, its spelling is the one offered, and that
        // includes leaving a character as it is. Only in Simplified text: the phrases are
        // Simplified ones, and Traditional text is not to be touched.
        if let phrases {
            let system = offered
            let isSimplified = { scripts[$0] == .simplified }
            for phrase in phrases.matches(in: source, where: isSimplified) {
                // A phrase that changes nothing is in the table only to keep a character
                // from being changed, and a short one is not believed; see
                // `ConversionGuards.shortestPhraseThatKeeps`.
                let onlyKeeps = phrase.written.indices.allSatisfy {
                    phrase.written[$0] == source[phrase.start + $0]
                }
                for (offset, written) in phrase.written.enumerated() {
                    let index = phrase.start + offset
                    guard written != system[index],
                        !ConversionGuards.prefersSystem(
                            to: written,
                            inPhraseOf: phrase.written.count, whichOnlyKeeps: onlyKeeps,
                            at: index, source: source, system: system),
                        // Read another way, the table agrees with the system. Two against
                        // one, and the one is only the reading that came first.
                        !phrases.hasPhrase(
                            writing: system[index], at: index, in: source, where: isSimplified)
                    else { continue }
                    offered[index] = written
                }
            }
        }

        let changed = source.indices.filter { offered[$0] != source[$0] }
        guard !changed.isEmpty else { return input }
        let objected = ConversionGuards.objections(source: source, offered: offered, at: changed)

        var result = source
        for index in changed {
            // A Traditional character is never rewritten. ICU has a few rules that run
            // the wrong way, and would write 剃发 for 剃髮.
            if isTraditionalOnly[index] { continue }
            if scripts[index] == .traditional, !isSimplifiedOnly(source[index]) { continue }
            if objected.contains(index) { continue }
            result[index] = offered[index]
        }
        return String(result)
    }

    /// The script each character's clause is written in.
    ///
    /// A clause is what lies between two punctuation marks. It decides for itself when
    /// its own characters say clearly, because an engine can change script between one
    /// sentence and the next. Clearly means by two characters or more: one Simplified
    /// character strayed into a Traditional sentence, which is what has been seen, must
    /// not turn the clause it landed in. A clause that says less than that goes with the
    /// whole text, where any majority decides; and a text that says nothing at all is
    /// taken for Simplified, because that is the only case in which there is anything
    /// to convert.
    private static func scripts(
        of source: [Character],
        simplifiedEvidence: Set<Int>,
        traditionalEvidence: [Bool],
        forced: Script?
    ) -> [Script] {
        if let forced { return Array(repeating: forced, count: source.count) }

        func script(simplified: Int, traditional: Int, by margin: Int) -> Script? {
            if traditional >= simplified + margin { return .traditional }
            if simplified >= traditional + margin { return .simplified }
            return nil
        }
        let whole =
            script(
                simplified: simplifiedEvidence.count,
                traditional: traditionalEvidence.count(where: { $0 }),
                by: 1
            ) ?? .simplified

        var scripts = Array(repeating: whole, count: source.count)
        var start = 0
        func close(at end: Int) {
            guard end > start else { return }
            let simplified = (start..<end).count(where: { simplifiedEvidence.contains($0) })
            let traditional = (start..<end).count(where: { traditionalEvidence[$0] })
            if let own = script(simplified: simplified, traditional: traditional, by: 2) {
                for index in start..<end { scripts[index] = own }
            }
        }
        for (index, character) in source.enumerated()
        where character.isPunctuation || character.isNewline {
            close(at: index)
            start = index + 1
        }
        close(at: source.count)
        return scripts
    }

    /// Whether a character is written only in Simplified text.
    ///
    /// It is if ICU would convert it standing alone, and Taiwan does not write it. The
    /// second half is what separates 这, which is nothing but the Simplified 這, from 干,
    /// 后 and 么, which ICU also converts alone and which are words in Taiwan. Big5 keeps
    /// the 5,401 characters Taiwan uses most in its first plane, and that is the test.
    static func isSimplifiedOnly(_ character: Character) -> Bool {
        guard !isCommonInTaiwan(character) else { return false }
        let alone = String(character)
        return transform(alone, Direction.simplifiedToTraditional.transformIdentifier) != alone
    }

    private static let big5 = String.Encoding(
        rawValue: CFStringConvertEncodingToNSStringEncoding(
            CFStringEncoding(CFStringEncodings.big5.rawValue)))

    static func isCommonInTaiwan(_ character: Character) -> Bool {
        guard let bytes = String(character).data(using: big5), bytes.count == 2 else {
            return false
        }
        return (0xA4...0xC6).contains(bytes[0])
    }

    private static func transform(_ input: String, _ identifier: String) -> String {
        let mutable = NSMutableString(string: input) as CFMutableString
        let applied = CFStringTransform(mutable, nil, identifier as CFString, false)
        return applied ? (mutable as String) : input
    }

    // MARK: - Annotated text

    /// Applies conversion to an annotated text, recording each converted run.
    ///
    /// Only the characters that actually change are recorded, so a sentence that was already
    /// Traditional passes through with no edits at all and nothing to explain to the user.
    ///
    /// The conversion is applied to the whole string rather than character by character,
    /// because ICU's transform is allowed to consider context. When it returns a string of a
    /// different length the per-run diff would be unreliable, so the whole text is replaced
    /// as a single edit instead.
    public func normalize(_ input: AnnotatedText) throws -> AnnotatedText {
        let source = input.rendered
        let converted = convert(source)
        guard converted != source else { return input }

        var output = input
        let sourceCharacters = Array(source)
        let convertedCharacters = Array(converted)

        guard sourceCharacters.count == convertedCharacters.count else {
            try output.replace(
                0..<sourceCharacters.count,
                with: converted,
                edit: Edit(layer: .script, ruleID: "script.\(direction.transformIdentifier)")
            )
            return output
        }

        // Collect the runs that differ, then apply them from the end so earlier offsets stay
        // valid as later ones are rewritten.
        var runs: [Range<Int>] = []
        var index = 0
        while index < sourceCharacters.count {
            guard sourceCharacters[index] != convertedCharacters[index] else {
                index += 1
                continue
            }
            let start = index
            while index < sourceCharacters.count,
                sourceCharacters[index] != convertedCharacters[index]
            {
                index += 1
            }
            runs.append(start..<index)
        }

        for run in runs.reversed() {
            let replacement = String(convertedCharacters[run])
            do {
                try output.replace(
                    run,
                    with: replacement,
                    edit: Edit(layer: .script, ruleID: "script.\(direction.transformIdentifier)")
                )
            } catch AnnotatedText.EditError.protectedSpan {
                // A higher-authority layer already decided this run. Script conversion is
                // the lowest-authority text change there is, so it yields rather than fails.
                continue
            }
        }
        return output
    }

    public func normalize(_ raw: String) throws -> AnnotatedText {
        try normalize(AnnotatedText(raw: raw))
    }
}
