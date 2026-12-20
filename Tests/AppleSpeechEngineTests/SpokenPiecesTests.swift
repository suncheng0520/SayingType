import SayingTypeCore
import Testing

@testable import AppleSpeechEngine

/// The system's recogniser answers in pieces and marks only the last one final. These
/// hold what is done with the pieces; the recogniser itself is not asked anything, since
/// it answers an application and not a test.
@Suite("Pieces the system's recogniser reports")
struct SpokenPiecesTests {

    /// A piece with a word at each end, which is all the times that matter here.
    private static func words(_ text: String, from start: Double, to end: Double)
        -> [TranscriptSegment]
    {
        [
            TranscriptSegment(text: String(text.prefix(1)), start: start, end: start + 0.2),
            TranscriptSegment(text: String(text.suffix(1)), start: end - 0.2, end: end),
        ]
    }

    private static func pieces(_ heard: [(String, Double, Double)]) -> SpokenPieces {
        var pieces = SpokenPieces()
        for (text, start, end) in heard {
            pieces.add(text: text, segments: words(text, from: start, to: end))
        }
        return pieces
    }

    @Test("every piece is kept, not the last alone")
    func everyPiece() {
        // The shape measured: three pieces over thirty seconds, the last one final.
        let pieces = Self.pieces([
            ("我今天早上去了圖書館，借了三本書", 1.92, 17.91),
            ("下午在家裡整理筆記", 19.59, 23.58),
            ("晚上打算早點睡", 26.01, 29.46),
        ])
        #expect(
            pieces.text(language: "zh-TW")
                == "我今天早上去了圖書館，借了三本書，下午在家裡整理筆記，晚上打算早點睡")
        #expect(pieces.pieces.count == 3)
    }

    @Test("one piece is that piece, with nothing added")
    func onePiece() {
        let pieces = Self.pieces([("今天天氣很好", 0.5, 2.4)])
        #expect(pieces.text(language: "zh-TW") == "今天天氣很好")
    }

    @Test("the last piece reported again as final is written once")
    func repeatedAtTheEnd() {
        // What the recogniser does when a recording ends in silence.
        let pieces = Self.pieces([
            ("下午在家裡整理筆記", 19.59, 23.58),
            ("晚上打算早點睡", 26.01, 29.46),
            ("晚上打算早點睡", 26.01, 29.46),
        ])
        #expect(pieces.text(language: "zh-TW") == "下午在家裡整理筆記，晚上打算早點睡")
    }

    @Test("a piece heard again and corrected takes the place of the first hearing")
    func heardAgain() {
        let pieces = Self.pieces([
            ("下午在家裡整理筆記", 19.59, 23.58),
            ("晚上打算早點水", 26.01, 29.46),
            ("晚上打算早點睡", 26.01, 29.50),
        ])
        #expect(pieces.text(language: "zh-TW") == "下午在家裡整理筆記，晚上打算早點睡")
    }

    @Test("a final result that holds everything replaces the pieces it covers")
    func everythingAgain() {
        // Not seen on this system. Earlier ones answered this way, and if a later one
        // does the text must not be written twice.
        let pieces = Self.pieces([
            ("我今天早上去了圖書館", 1.92, 9.0),
            ("下午在家裡整理筆記", 11.0, 15.0),
            ("我今天早上去了圖書館，下午在家裡整理筆記", 1.92, 15.0),
        ])
        #expect(pieces.text(language: "zh-TW") == "我今天早上去了圖書館，下午在家裡整理筆記")
        #expect(pieces.pieces.count == 1)
    }

    @Test("a piece that begins a moment before the last one ended is still a new piece")
    func timesAreEstimates() {
        let pieces = Self.pieces([
            ("我今天早上去了圖書館", 1.0, 5.0),
            ("下午在家裡整理筆記", 4.9, 8.0),
        ])
        #expect(pieces.pieces.count == 2)
    }

    @Test("a piece that already ends in a mark gets no comma after it")
    func alreadyMarked() {
        let pieces = Self.pieces([
            ("你明天會來嗎？", 0.5, 2.0),
            ("我想先確認一下", 4.0, 6.0),
        ])
        #expect(pieces.text(language: "zh-TW") == "你明天會來嗎？我想先確認一下")
    }

    @Test("a piece with nothing in it is not a piece")
    func nothingInIt() {
        var pieces = Self.pieces([("今天天氣很好", 0.5, 2.4)])
        pieces.add(text: "  \n", segments: [])
        pieces.add(text: "", segments: Self.words("x", from: 5, to: 6))
        #expect(pieces.pieces.count == 1)
        #expect(pieces.text(language: "zh-TW") == "今天天氣很好")
    }

    @Test("nothing heard is no text")
    func nothingHeard() {
        let pieces = SpokenPieces()
        #expect(pieces.isEmpty)
        #expect(pieces.text(language: "zh-TW").isEmpty)
        #expect(pieces.segments.isEmpty)
    }

    @Test("with no times, the same words twice running are written once and others kept")
    func withoutTimes() {
        var pieces = SpokenPieces()
        pieces.add(text: "今天天氣很好", segments: [])
        pieces.add(text: "今天天氣很好", segments: [])
        pieces.add(text: "我們出去走走", segments: [])
        #expect(pieces.text(language: "zh-TW") == "今天天氣很好，我們出去走走")
    }

    @Test("the words keep their times, in the order heard")
    func segments() {
        let pieces = Self.pieces([
            ("今天天氣很好", 0.5, 2.4),
            ("我們出去走走", 4.0, 6.0),
            ("我們出去走走", 4.0, 6.0),
        ])
        #expect(pieces.segments.map(\.text) == ["今", "好", "我", "走"])
        #expect(pieces.segments.first?.start == 0.5)
        #expect(pieces.segments.last?.end == 6.0)
    }

    @Test("a language written with spaces gets a comma and a space, or a space after a mark")
    func spacedLanguages() {
        let plain = Self.pieces([("it was raining", 0.5, 2.0), ("so we stayed in", 4.0, 6.0)])
        #expect(plain.text(language: "en-US") == "it was raining, so we stayed in")
        let marked = Self.pieces([("Was it raining?", 0.5, 2.0), ("We stayed in", 4.0, 6.0)])
        #expect(marked.text(language: "en-US") == "Was it raining? We stayed in")
    }

    @Test("the mark for a pause is the language's own")
    func pauseMarks() {
        #expect(SpokenPieces.pause(in: "zh-TW") == "，")
        #expect(SpokenPieces.pause(in: "zh_Hant_TW") == "，")
        #expect(SpokenPieces.pause(in: "ja-JP") == "、")
        #expect(SpokenPieces.pause(in: "en-US") == ",")
    }
}
