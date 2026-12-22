import Foundation

/// Scores how alike two pieces of Chinese text sound, and decides whether that is enough.
///
/// The scoring part is straightforward. The deciding part is the hard part, and the reason
/// this type carries so many guards.
///
/// Measured on this project's own cases, phonetic similarity does not separate the errors we
/// must fix from the words we must leave alone. `鼠疫` against `數億` scores 0.950 and must
/// not match. `卡謬` against `卡繆` scores 0.875 and must. No threshold sits between them,
/// and tuning the weights cannot create one, because the two pairs differ by the same
/// amount: one tone on one syllable. Mandarin is dense in homophones and that density is a
/// property of the language, not a defect of the metric. The numbers are in
/// `docs/measurements.md`.
///
/// So similarity is a candidate generator and never an authority. What makes a substitution
/// safe is the evidence around it: the entry opted in, the term is long enough to be
/// distinctive, the winner is clearly ahead of the runner-up, and the text being replaced is
/// not already an ordinary word. Anything short of all four becomes a suggestion the user
/// can accept, rather than an edit made on their behalf.
public struct PhoneticMatcher: Sendable {

    // MARK: - Confusion sets for Taiwanese Mandarin

    /// Onsets speakers here routinely merge. A difference within a set is a near miss
    /// rather than a different word.
    static let confusableInitials: [Set<String>] = [
        ["zh", "z"], ["ch", "c"], ["sh", "s"],
        ["n", "l"], ["r", "l"], ["f", "h"],
        ["r", ""], ["y", ""], ["w", ""],
    ]

    /// Rhymes that merge the same way. The nasal pairs are the big ones in Taiwan.
    static let confusableFinals: [Set<String>] = [
        ["an", "ang"], ["en", "eng"], ["in", "ing"],
        ["uan", "uang"], ["ian", "iang"], ["un", "ong"],
        ["ou", "u"], ["uo", "o"], ["ie", "ei"],
        ["iu", "ou", "u"], ["e", "o"], ["ai", "ei"],
    ]

    // MARK: - Thresholds

    /// Below this, two terms are not candidates at all.
    public static let candidateThreshold = 0.78
    /// A silent substitution needs at least this.
    public static let applyThreshold = 0.86
    /// And it needs to be this far ahead of the next best candidate, so that a term sitting
    /// in a crowded corner of the homophone space is never chosen on a coin flip.
    public static let requiredMargin = 0.08
    /// Two-syllable terms collide with too much ordinary vocabulary to be matched by sound.
    public static let minimumSyllables = 3

    public init() {}

    // MARK: - Scoring

    static func confused(_ a: String, _ b: String, in sets: [Set<String>]) -> Bool {
        sets.contains { $0.contains(a) && $0.contains(b) }
    }

    /// Normalised edit distance between two short strings, 0 identical to 1 unrelated.
    static func letterDistance(_ a: String, _ b: String) -> Double {
        let x = Array(a)
        let y = Array(b)
        if x.isEmpty && y.isEmpty { return 0 }
        if x.isEmpty || y.isEmpty { return 1 }
        var previous = Array(0...y.count)
        var current = [Int](repeating: 0, count: y.count + 1)
        for i in 1...x.count {
            current[0] = i
            for j in 1...y.count {
                current[j] = min(
                    previous[j] + 1,
                    current[j - 1] + 1,
                    previous[j - 1] + (x[i - 1] == y[j - 1] ? 0 : 1)
                )
            }
            swap(&previous, &current)
        }
        return Double(previous[y.count]) / Double(max(x.count, y.count))
    }

    /// Distance between two syllables, 0 identical to 1 unrelated.
    static func distance(_ a: Syllable, _ b: Syllable) -> Double {
        var total = 0.0
        if a.initial != b.initial {
            total +=
                confused(a.initial, b.initial, in: confusableInitials)
                ? 0.15
                : 0.55 * max(0.5, letterDistance(a.initial, b.initial))
        }
        if a.final != b.final {
            total +=
                confused(a.final, b.final, in: confusableFinals)
                ? 0.15
                : 0.55 * max(0.5, letterDistance(a.final, b.final))
        }
        // A tone difference counts, but lightly. Recognition errors frequently change the
        // tone, so weighting it heavily would reject the very cases we exist to fix.
        if a.tone != b.tone { total += 0.10 }
        return min(total, 1)
    }

    /// How alike two strings sound, 1 identical to 0 unrelated.
    public func similarity(_ a: String, _ b: String) -> Double {
        similarity(Sound(of: a), Sound(of: b))
    }

    /// A piece of text with its syllables, worked out once.
    ///
    /// Working them out is the dear part, and whoever compares one text with many has no need
    /// to do it again for each. Done again every time, it was most of what correcting a long
    /// dictation cost: 1.4 s for 1,200 characters, against 0.3 s.
    struct Sound: Sendable {
        let text: String
        let syllables: [Syllable]

        init(of text: String) {
            self.text = text
            syllables = Pinyin.syllables(of: text)
        }

        /// From syllables already worked out, for a piece of a longer text.
        init(text: String, syllables: [Syllable]) {
            self.text = text
            self.syllables = syllables
        }
    }

    func similarity(_ a: Sound, _ b: Sound) -> Double {
        let left = a.syllables
        let right = b.syllables
        guard !left.isEmpty, !right.isEmpty else { return a.text == b.text ? 1 : 0 }

        var previous = (0...right.count).map(Double.init)
        var current = [Double](repeating: 0, count: right.count + 1)
        for i in 1...left.count {
            current[0] = Double(i)
            for j in 1...right.count {
                current[j] = min(
                    previous[j] + 1,
                    current[j - 1] + 1,
                    previous[j - 1] + Self.distance(left[i - 1], right[j - 1])
                )
            }
            swap(&previous, &current)
        }
        return max(0, 1 - previous[right.count] / Double(max(left.count, right.count)))
    }

    // MARK: - Deciding

    /// Whether a run of text is a single word to the system's own Chinese segmenter.
    ///
    /// This is the guard that keeps `數億` and `樹葉` intact. If recognition produced an
    /// ordinary word, the user probably said an ordinary word, and replacing it would be
    /// rewriting them. It is a prior and not a proof: `卡謬` is in the system lexicon too,
    /// so a correction we would like to make is blocked and becomes a suggestion instead.
    /// That is the right way to be wrong here.
    public static func isSingleLexicalWord(_ text: String) -> Bool {
        let cf = text as CFString
        let range = CFRange(location: 0, length: CFStringGetLength(cf))
        guard
            let tokenizer = CFStringTokenizerCreate(
                kCFAllocatorDefault,
                cf,
                range,
                kCFStringTokenizerUnitWord,
                Locale(identifier: "zh_TW") as CFLocale
            )
        else { return false }

        var tokens = 0
        while CFStringTokenizerAdvanceToNextToken(tokenizer) != [] {
            tokens += 1
            if tokens > 1 { return false }
        }
        return tokens == 1
    }

    public enum Decision: Sendable, Equatable {
        /// Safe to write into the user's text.
        case apply(score: Double)
        /// Offer it, do not write it.
        case suggest(score: Double, because: String)
        /// Not a candidate.
        case reject
    }

    /// Decides what to do with the best candidate for a run of text.
    ///
    /// Every condition has to hold for a silent substitution. They are checked in the order
    /// that produces the most useful explanation when one fails.
    public func decide(
        heard: String,
        entry: DictionaryEntry,
        score: Double,
        runnerUp: Double
    ) -> Decision {
        guard entry.match == .phonetic else { return .reject }
        guard score >= Self.candidateThreshold else { return .reject }

        let syllables = Pinyin.syllables(of: heard).count
        if syllables < Self.minimumSyllables {
            return .suggest(
                score: score,
                because: "\(syllables) syllables is too short to match by sound safely"
            )
        }
        if score < Self.applyThreshold {
            return .suggest(score: score, because: "below the threshold for a silent change")
        }
        if score - runnerUp < Self.requiredMargin {
            return .suggest(score: score, because: "another entry sounds almost as close")
        }
        if Self.isSingleLexicalWord(heard) {
            return .suggest(
                score: score,
                because: "\"\(heard)\" is already an ordinary word"
            )
        }
        return .apply(score: score)
    }
}
