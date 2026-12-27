import Foundation

/// Where the words of a Simplified text begin and end, as the system divides it.
///
/// Chinese is written without spaces, so this is an opinion and not a reading: it finds a
/// heel, 后跟, in 王后跟国王. It is asked to settle something the phrases leave open, and
/// never to overrule what they agree on (`docs/measurements.md` section 67).
struct WordDivision {

    /// Whether a word begins or ends before each character, and after the last one.
    private let edges: [Bool]

    /// The language is stated, and is not the person's. The system divides Simplified text
    /// by the Traditional lexicon when it is asked in Taiwan's, and that lexicon does not
    /// have the words: 困难 came apart as 困 and 难.
    private static let language = Locale(identifier: "zh-Hans")

    init(of text: [Character]) {
        edges = Self.edges(of: text)
    }

    /// Nothing is an edge when the system will not say, so that nothing is a word.
    ///
    /// A clause at a time. Given a whole text the system divides a clause by what came
    /// before it: 考卷发下来了 is right by itself, and after 问卷发下去了 it was cut as 考,
    /// 卷发. The same words should not be written two ways, least of all in the preview,
    /// where the text grows as it is looked at.
    private static func edges(of text: [Character]) -> [Bool] {
        var edges = Array(repeating: false, count: text.count + 1)
        let string = String(text) as CFString
        guard
            let tokenizer = CFStringTokenizerCreate(
                kCFAllocatorDefault, string, CFRange(location: 0, length: 0),
                kCFStringTokenizerUnitWord, language as CFLocale)
        else { return edges }

        // The system counts in UTF-16, and a character here may be several of those.
        var offsets: [Int] = []
        var indexAt: [Int: Int] = [:]
        var offset = 0
        for (index, character) in text.enumerated() {
            offsets.append(offset)
            indexAt[offset] = index
            offset += character.utf16.count
        }
        offsets.append(offset)
        indexAt[offset] = text.count

        var isInWord = Array(repeating: false, count: text.count)
        for clause in text.indices.split(whereSeparator: {
            text[$0].isPunctuation || text[$0].isNewline
        }) {
            let (start, end) = (offsets[clause.startIndex], offsets[clause.endIndex])
            CFStringTokenizerSetString(
                tokenizer, string, CFRange(location: start, length: end - start))
            while CFStringTokenizerAdvanceToNextToken(tokenizer) != [] {
                let range = CFStringTokenizerGetCurrentTokenRange(tokenizer)
                guard let first = indexAt[range.location],
                    let next = indexAt[range.location + range.length], first < next
                else { continue }
                edges[first] = true
                edges[next] = true
                for index in first..<next { isInWord[index] = true }
            }
        }
        // Punctuation and spaces are in no word, and words end at them.
        for index in text.indices where !isInWord[index] {
            edges[index] = true
            edges[index + 1] = true
        }
        return edges
    }

    /// How long the word is that begins with this character. Nil when none does.
    func lengthOfWord(from start: Int) -> Int? {
        guard start >= 0, start < edges.count - 1, edges[start] else { return nil }
        return edges[(start + 1)...].firstIndex(of: true).map { $0 - start }
    }

    /// Whether these characters are one word or several, with none of them cut.
    func isWhole(from start: Int, length: Int) -> Bool {
        guard length > 0, start >= 0, start + length < edges.count else { return false }
        return edges[start] && edges[start + length]
    }

    func isOneWord(from start: Int, length: Int) -> Bool {
        isWhole(from: start, length: length)
            && !((start + 1)..<(start + length)).contains { edges[$0] }
    }
}
