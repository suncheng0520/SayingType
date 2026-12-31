import Foundation

/// The mark at the end of a piece of speech that goes on after it.
///
/// An engine that punctuates closes whatever it is given with a full stop, since for all it
/// knows the recording is over. A piece of a longer recording stops at a quiet moment, and
/// a quiet moment is also where a person stops to think, halfway through a sentence:
/// 我昨天讀這本書的時候。想到一件事. So that full stop says nothing. The mark is taken from
/// another text of the same place, which the engine wrote when it could hear past it, and
/// is whatever the engine judged there: a comma, a full stop, or nothing.
///
/// Only the mark is taken. The words stay the piece's own, and the two texts need not agree
/// about them, and often do not.
enum PieceEnding {

    /// The text without the full stop an engine put at its end.
    ///
    /// Only a full stop goes. A question mark says something about what was heard, and an
    /// ellipsis was written on purpose.
    static func unfinished(_ text: String) -> String {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let last = trimmed.last, last == "。" || last == "." else { return trimmed }
        let rest = trimmed.dropLast()
        // "..." is three of them, and not a sentence ending.
        if last == ".", rest.last == "." { return trimmed }
        return String(rest)
    }

    /// Whether the piece ends in a full stop, and so in a mark that says nothing.
    static func isClosed(_ piece: String) -> Bool {
        unfinished(piece) != piece.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// The piece, with the mark `find` gives for the end of its words in place of its full
    /// stop. A piece that ends any other way is left as it is.
    ///
    /// When the place cannot be found there is nothing to go by, and a pause is written as
    /// a comma: a comma where a sentence ended is a small thing, and a full stop in the
    /// middle of one is not.
    static func mended(_ piece: String, mark find: (_ words: String) -> String?) -> String {
        let trimmed = piece.trimmingCharacters(in: .whitespacesAndNewlines)
        guard isClosed(trimmed), let closing = trimmed.last else { return trimmed }
        let words = unfinished(trimmed)
        return words + (find(words) ?? (closing == "。" ? "，" : ","))
    }

    /// The mark `heard` has where `words` end in it: empty when it runs straight on, nil
    /// when the place cannot be found.
    ///
    /// The place is found by the last few characters of `words`, the longest run of them
    /// first, and where they are said more than once it is the one nearest to where the
    /// end is expected.
    ///
    /// - Parameters:
    ///   - expected: how many characters into `heard` the end should be, marks not counted.
    ///   - slack: how far from there it may be.
    ///   - lengths: how many characters to look for, longest first.
    static func mark(
        after words: String, in heard: String, near expected: Int, within slack: Int = .max,
        lengths: [Int]
    ) -> String? {
        let said = words.filter(isSpoken)
        let all = Array(heard)
        let spoken = all.indices.filter { isSpoken(all[$0]) }
        guard !said.isEmpty else { return nil }

        let usable = lengths.filter { $0 <= said.count }
        for length in usable.isEmpty ? [said.count] : usable where length <= spoken.count {
            let ending = Array(said.suffix(length))
            let places = (length...spoken.count).filter { end in
                abs(end - expected) <= slack
                    && (0..<length).allSatisfy { all[spoken[end - length + $0]] == ending[$0] }
            }
            guard let end = places.min(by: { abs($0 - expected) < abs($1 - expected) })
            else { continue }
            // 《鼠疫》， has its comma after the bracket.
            let next = all[(spoken[end - 1] + 1)...].first { !closingBrackets.contains($0) }
            return next.flatMap { closingMarks.contains($0) ? String($0) : nil } ?? ""
        }
        return nil
    }

    /// How many characters of a text are said aloud: everything but marks and spaces.
    static func spokenCount(_ text: String) -> Int {
        text.count(where: isSpoken)
    }

    /// Two pieces as one text. A language written without spaces has one all the same
    /// between two words of a language that is: Visual Studio, not VisualStudio.
    static func joined(_ first: String, _ second: String, separator: String) -> String {
        guard let last = first.last, let next = second.first else { return first + second }
        let wordsMeet = isLatinWordCharacter(last) && isLatinWordCharacter(next)
        return first + (separator.isEmpty && wordsMeet ? " " : separator) + second
    }

    static func isLatinWordCharacter(_ character: Character) -> Bool {
        character.isASCII && (character.isLetter || character.isNumber)
    }

    /// The marks that can end a clause. An opening bracket belongs to what follows.
    private static let closingMarks: Set<Character> = [
        "，", "。", "？", "！", "、", "；", "：", ",", ".", "?", "!", ";", ":",
    ]

    private static let closingBrackets: Set<Character> = [
        "》", "〉", "」", "』", "）", "】", "”", "’", ")", "]",
    ]

    private static func isSpoken(_ character: Character) -> Bool {
        character.isLetter || character.isNumber
    }
}
