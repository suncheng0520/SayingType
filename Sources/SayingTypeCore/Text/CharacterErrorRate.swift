import Foundation

/// How far a recognised sentence is from what was actually said, counted in characters.
///
/// Character error rate rather than word error rate, because Chinese has no spaces to count
/// words by, and segmenting it first would make the score depend on the segmenter.
///
/// Punctuation, spacing and letter case are ignored. They are real differences, but they are
/// formatting, which the rule engine owns; folding them into this number would let a model
/// that hears every word and punctuates differently lose to one that hears less.
public enum CharacterErrorRate {

    public struct Score: Sendable, Equatable {
        /// Insertions, deletions and substitutions needed to turn the hypothesis into the
        /// reference.
        public var edits: Int
        /// Characters in the reference, after normalisation.
        public var referenceLength: Int

        public init(edits: Int, referenceLength: Int) {
            self.edits = edits
            self.referenceLength = referenceLength
        }

        /// Edits per reference character. Can exceed 1 when the hypothesis is much longer
        /// than the reference, which is what invented text looks like.
        public var rate: Double {
            referenceLength == 0 ? (edits == 0 ? 0 : 1) : Double(edits) / Double(referenceLength)
        }

        /// Sums two scores, so a set of sentences is scored by its total characters rather
        /// than by averaging per-sentence rates, which would let a short sentence count as
        /// much as a long one.
        public static func + (left: Score, right: Score) -> Score {
            Score(
                edits: left.edits + right.edits,
                referenceLength: left.referenceLength + right.referenceLength)
        }
    }

    /// Letters and digits only, lowercased.
    public static func normalise(_ text: String) -> [Character] {
        text.lowercased().filter { $0.isLetter || $0.isNumber }
    }

    public static func score(reference: String, hypothesis: String) -> Score {
        let expected = normalise(reference)
        let actual = normalise(hypothesis)
        return Score(edits: distance(expected, actual), referenceLength: expected.count)
    }

    /// Levenshtein distance, keeping two rows rather than the whole table.
    static func distance(_ left: [Character], _ right: [Character]) -> Int {
        if left.isEmpty { return right.count }
        if right.isEmpty { return left.count }
        var previous = Array(0...right.count)
        var current = [Int](repeating: 0, count: right.count + 1)
        for (row, leftCharacter) in left.enumerated() {
            current[0] = row + 1
            for (column, rightCharacter) in right.enumerated() {
                let substitution = previous[column] + (leftCharacter == rightCharacter ? 0 : 1)
                current[column + 1] = min(
                    substitution, previous[column + 1] + 1, current[column] + 1)
            }
            swap(&previous, &current)
        }
        return previous[right.count]
    }
}
