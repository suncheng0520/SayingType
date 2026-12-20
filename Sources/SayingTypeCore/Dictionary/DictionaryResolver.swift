import Foundation

/// Rewrites recognised text into the canonical forms the user's dictionaries declare.
///
/// Matching is longest-first, left to right, non-overlapping. Only verbatim alias hits are
/// applied; pronunciation matching is a separate, guarded path because it was measured not
/// to separate the cases that must be fixed from the cases that must be left alone.
public struct DictionaryResolver: Sendable {
    public let dictionary: TermDictionary
    /// Absent by default. Pronunciation matching is opt-in for the resolver as a whole and
    /// again per entry, because it is the only part of this layer that can change a word the
    /// user actually said.
    public let phonetics: PhoneticMatcher?

    public init(dictionary: TermDictionary, phonetics: PhoneticMatcher? = nil) {
        self.dictionary = dictionary
        self.phonetics = phonetics
    }

    /// Entries that opted in to pronunciation matching, with their sounds precomputed.
    private var phoneticEntries: [(entry: DictionaryEntry, form: PhoneticMatcher.Sound)] {
        dictionary.entries
            .filter { $0.match == .phonetic }
            .flatMap { entry in
                entry.matchableForms.map {
                    (entry: entry, form: PhoneticMatcher.Sound(of: $0))
                }
            }
    }

    /// One thing the resolver decided to do, before anything is applied.
    struct Match {
        var offsets: Range<Int>
        var replacement: String
        var entry: DictionaryEntry
        /// True when the text already reads as the canonical form, so nothing changes.
        var isNoOp: Bool
    }

    /// Finds every match in a string, longest-first and non-overlapping.
    ///
    /// Canonical forms are in the index alongside the aliases, so at a position where both a
    /// canonical form and an alias nested inside it could match, the longer canonical form
    /// wins and is recorded as a no-op. That is what stops a second pass turning
    /// `《奧德賽》` into `《《奧德賽》》`.
    func matches(in text: String) -> [Match] {
        let characters = Array(text)
        guard !characters.isEmpty, !dictionary.isEmpty else { return [] }

        var found: [Match] = []
        var position = 0
        let maximum = dictionary.maximumFormLength

        while position < characters.count {
            var matchedLength = 0
            var longest = min(maximum, characters.count - position)
            while longest > 0 {
                let candidate = String(characters[position..<(position + longest)])
                let range = position..<(position + longest)
                // An entry can refuse a position: `荒謬` is Camus's concept on its own and
                // part of the ordinary word `荒謬感` when `感` follows. A refusal falls
                // through to a shorter candidate rather than stopping the scan.
                if let entry = dictionary.entry(for: candidate),
                    entry.fits(range: range, in: characters)
                {
                    found.append(
                        Match(
                            offsets: position..<(position + longest),
                            replacement: entry.canonical,
                            entry: entry,
                            isNoOp: candidate == entry.canonical
                        ))
                    matchedLength = longest
                    break
                }
                longest -= 1
            }
            position += max(matchedLength, 1)
        }
        return found
    }

    /// Applies every match to an annotated text.
    ///
    /// Replacements are applied from the end backwards so that the offsets computed against
    /// the current rendering stay valid as earlier ones are rewritten.
    ///
    /// A term the user already said in canonical form is annotated rather than skipped. The
    /// text does not change, but the span and its category appear, so a rule sees the same
    /// structure whether the user said `奧德賽` or `《奧德賽》`. Without this, a rule that
    /// depends on a neighbouring category would fire or not depending on how the user
    /// happened to phrase the sentence, which is exactly the kind of inconsistency that is
    /// hard to diagnose later. `Segment.isChange` distinguishes the two for the interface.
    public func resolve(_ input: AnnotatedText) throws -> AnnotatedText {
        var output = input
        let found = matches(in: input.rendered)
        for match in found.reversed() {
            try output.replace(
                match.offsets,
                with: match.replacement,
                edit: Edit(
                    layer: .dictionary,
                    category: match.entry.category,
                    certainty: .exact
                )
            )
        }
        guard let phonetics else { return output }
        return try applyPhonetics(
            phonetics,
            to: output,
            original: input.rendered,
            avoiding: found.map(\.offsets)
        )
    }

    /// The best-sounding entry for a run of text, with the runner-up's score.
    ///
    /// The runner-up matters as much as the winner. A term sitting in a crowded corner of
    /// the homophone space has several near-equal candidates, and choosing among them by a
    /// hundredth of a point would be guessing at what the user meant.
    func bestPhoneticCandidate(
        for text: String,
        using matcher: PhoneticMatcher,
        among entries: [(entry: DictionaryEntry, form: PhoneticMatcher.Sound)]
    ) -> (entry: DictionaryEntry, score: Double, runnerUp: Double)? {
        let heard = PhoneticMatcher.Sound(of: text)
        var best: (entry: DictionaryEntry, score: Double)?
        var runnerUp = 0.0
        for candidate in entries {
            let score = matcher.similarity(heard, candidate.form)
            if let current = best {
                if score > current.score {
                    if candidate.entry.canonical != current.entry.canonical {
                        runnerUp = max(runnerUp, current.score)
                    }
                    best = (candidate.entry, score)
                } else if candidate.entry.canonical != current.entry.canonical {
                    // A different canonical form that sounds almost as close is what the
                    // margin guard exists for. Another spelling of the SAME entry is not
                    // competition and must not suppress its own match.
                    runnerUp = max(runnerUp, score)
                }
            } else {
                best = (candidate.entry, score)
            }
        }
        guard let best else { return nil }
        return (best.entry, best.score, runnerUp)
    }

    private func applyPhonetics(
        _ matcher: PhoneticMatcher,
        to input: AnnotatedText,
        original: String,
        avoiding covered: [Range<Int>]
    ) throws -> AnnotatedText {
        let entries = phoneticEntries
        guard !entries.isEmpty else { return input }

        let characters = Array(original)
        let lengths = Set(entries.map { $0.form.text.count })
        guard let shortest = lengths.min(), let longest = lengths.max() else { return input }

        // A candidate window may only cover characters that carry a pronunciation.
        //
        // Without this the window happily swallows punctuation: `奧得賽。` has exactly the
        // syllables of `奧得賽`, scores identically, and gets replaced whole, so the sentence
        // loses its full stop. With a comma it was worse, because the comma simply
        // disappeared. Deleting punctuation the user dictated is precisely the kind of
        // silent rewriting this project exists not to do.
        let pronounceable = characters.map { character -> Bool in
            if character.isWhitespace { return false }
            if character.isLetter || character.isNumber { return true }
            return character.unicodeScalars.allSatisfy { $0.properties.isIdeographic }
        }

        typealias Outcome = (
            offsets: Range<Int>, entry: DictionaryEntry, decision: PhoneticMatcher.Decision
        )
        var decisions: [Outcome] = []
        var position = 0
        while position < characters.count {
            if covered.contains(where: { $0.contains(position) }) || !pronounceable[position] {
                position += 1
                continue
            }
            var matched = 0
            var length = min(longest, characters.count - position)
            while length >= shortest {
                let end = position + length
                if covered.contains(where: { $0.lowerBound < end && position < $0.upperBound }) {
                    length -= 1
                    continue
                }
                guard pronounceable[position..<end].allSatisfy({ $0 }) else {
                    length -= 1
                    continue
                }
                let heard = String(characters[position..<end])
                // Text already equal to a canonical form was handled by the exact pass.
                if let candidate = bestPhoneticCandidate(
                    for: heard, using: matcher, among: entries
                ), candidate.entry.canonical != heard {
                    let decision = matcher.decide(
                        heard: heard,
                        entry: candidate.entry,
                        score: candidate.score,
                        runnerUp: candidate.runnerUp
                    )
                    if decision != .reject {
                        decisions.append((position..<end, candidate.entry, decision))
                        matched = length
                        break
                    }
                }
                length -= 1
            }
            position += max(matched, 1)
        }

        var output = input
        for item in decisions.reversed() {
            switch item.decision {
            case .apply(let score):
                try output.replace(
                    item.offsets,
                    with: item.entry.canonical,
                    edit: Edit(
                        layer: .dictionary,
                        category: item.entry.category,
                        certainty: .phonetic(score: score)
                    )
                )
            case .suggest(let score, let reason):
                output.suggest(
                    item.offsets,
                    proposed: item.entry.canonical,
                    edit: Edit(
                        original: String(characters[item.offsets]),
                        layer: .dictionary,
                        category: item.entry.category,
                        ruleID: reason,
                        certainty: .suggested(score: score)
                    )
                )
            case .reject:
                continue
            }
        }
        return output
    }

    public func resolve(_ raw: String) throws -> AnnotatedText {
        try resolve(AnnotatedText(raw: raw))
    }

    /// Every term the dictionary would recognise in this text, used by the Context Engine to
    /// decide which canonical forms are worth spending decoder prompt tokens on.
    public func terms(mentionedIn text: String) -> [DictionaryEntry] {
        var seen = Set<String>()
        return matches(in: text).compactMap { match in
            let key = match.entry.category + "\u{1}" + match.entry.canonical
            guard seen.insert(key).inserted else { return nil }
            return match.entry
        }
    }
}
