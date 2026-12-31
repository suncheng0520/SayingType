import Foundation
import Testing

@testable import SayingTypeCore

/// A recording longer than an engine takes at once. The engine is played by a closure that
/// says what is heard in each stretch it is asked about.
@Suite("Reading a long recording in pieces")
struct LongRecordingTests {

    /// Ten samples a second, so that the figures can be read: cut at 58 s, over at 110 s.
    private let rate = 10.0
    private let pieces = [0..<580, 580..<1100]
    /// Eight seconds before the cut and six after it.
    private let across = 500..<640

    /// What is typed when the two pieces are heard as given, and so is the stretch across
    /// the cut.
    private func typed(
        _ first: String?, _ second: String?, across: String?, language: String = "zh"
    ) -> String {
        let segments = LongRecording.segments(of: pieces, sampleRate: rate) { range in
            switch range {
            case pieces[0]: first
            case pieces[1]: second
            default: across
            }
        }
        return LongRecording.text(of: segments, language: language)
    }

    /// The stretches asked about, in order.
    private func asked(
        of pieces: [Range<Int>], hearing: (Range<Int>) -> String?
    ) -> [Range<Int>] {
        var asked: [Range<Int>] = []
        _ = LongRecording.segments(of: pieces, sampleRate: rate) { range in
            asked.append(range)
            return hearing(range)
        }
        return asked
    }

    // MARK: - The mark at a cut

    @Test(
        "the mark at a cut is the one written there when both sides are heard",
        arguments: [
            // Halfway through a sentence, after a comma's worth of thought.
            ("昨天讀完了這本書，後來想到一件", "我昨天讀完了這本書，後來想到一件事。"),
            // Halfway through, with nothing to mark at all.
            ("昨天讀完了這本書後來想到一件", "我昨天讀完了這本書後來想到一件事。"),
            // One sentence was over and the next began.
            ("昨天讀完了這本書。後來想到一件", "我昨天讀完了這本書。後來想到一件事。"),
            // What was closed as a statement turns out to have been a question.
            ("昨天讀完了這本書？後來想到一件", "我昨天讀完了這本書？後來想到一件事。"),
            // The mark stands after the bracket a title or a quotation closes with.
            ("昨天讀完了《這本書》，後來想到一件", "我昨天讀完了這本書，後來想到一件事。"),
            // An opening bracket belongs to what follows.
            ("昨天讀完了這本書「後來」想到一件", "我昨天讀完了這本書後來想到一件事。"),
        ])
    func markAcross(heard: String, result: String) {
        #expect(typed("我昨天讀完了這本書。", "後來想到一件事。", across: heard) == result)
    }

    @Test("a piece that ends with a title keeps its bracket, and gets the mark after it")
    func titleAtTheCut() {
        #expect(
            typed("我昨天讀完了《這本書》。", "後來想到一件事。", across: "昨天讀完了《這本書》，後來想到")
                == "我昨天讀完了《這本書》，後來想到一件事。")
        #expect(
            typed("我昨天讀完了《這本書》。", "後來想到一件事。", across: "昨天讀完了這本書，後來想到")
                == "我昨天讀完了《這本書》，後來想到一件事。")
    }

    @Test("only the mark changes, whatever the two hearings make of the words")
    func wordsStay() {
        // 她 for 他, 做 for 作, and a word that is not in the piece.
        #expect(
            typed("他說這個作法很好。", "可是要花很多時間。", across: "嗯她說這個做法很好，可是要花很多")
                == "他說這個作法很好，可是要花很多時間。")
    }

    @Test("words said twice near a cut are matched where the cut is")
    func repeatedWords() {
        // 我們可以先從這裡開始 is said before the cut and again after it.
        #expect(
            typed(
                "我覺得我們可以先從這裡開始。", "不然的話我們可以先從這裡開始。",
                across: "我覺得我們可以先從這裡開始，不然的話我們可以先從這裡開始。")
                == "我覺得我們可以先從這裡開始，不然的話我們可以先從這裡開始。")
        // Twice before it, and the piece ends with the second.
        #expect(
            typed(
                "我們可以先從這裡開始。我說我們可以先從這裡開始。", "不過要先問他願不願意一起來幫忙做。",
                across: "我們可以先從這裡開始。我說我們可以先從這裡開始，不過要先問他願不願意一起來幫忙做")
                == "我們可以先從這裡開始。我說我們可以先從這裡開始，不過要先問他願不願意一起來幫忙做。")
    }

    @Test(
        "a comma where the place cannot be found: a full stop inside a sentence is the worse of the two",
        arguments: ["完全不一樣的一句話。", "", nil])
    func placeNotFound(heard: String?) {
        #expect(
            typed("我昨天讀完了這本書。", "後來想到一件事。", across: heard)
                == "我昨天讀完了這本書，後來想到一件事。")
    }

    @Test("a piece of a word or two is still matched")
    func shortPiece() {
        #expect(typed("好。", "我們開始吧。", across: "好，我們開始") == "好，我們開始吧。")
    }

    // MARK: - What is asked

    @Test("the stretch asked about is eight seconds before the cut and six after")
    func stretchAcross() {
        #expect(asked(of: pieces) { _ in "一句話。" } == pieces + [across])
    }

    @Test("the stretch stays inside the recording")
    func stretchIsHeld() {
        // Cut five seconds in, and over three seconds later.
        #expect(asked(of: [0..<50, 50..<80]) { _ in "一句話。" } == [0..<50, 50..<80, 0..<80])
    }

    @Test("a recording in one piece is read once, and keeps its full stop")
    func onePiece() {
        #expect(asked(of: [0..<580]) { _ in "一句話。" } == [0..<580])
        #expect(LongRecording.segments(of: [0..<580]) { _ in "一句話。" }.map(\.text) == ["一句話。"])
    }

    @Test(
        "only a full stop is asked about: anything else was heard, and stays",
        arguments: ["真的嗎？", "太好了！", "然後……", "等等...", "還沒說完，", "還沒說完"])
    func otherMarksStay(first: String) {
        #expect(asked(of: pieces) { $0 == pieces[0] ? first : "後來呢。" } == pieces)
        #expect(typed(first, "後來呢。", across: "不該問的") == first + "後來呢。")
    }

    @Test("where nobody spoke afterwards there is no cut to mend")
    func nothingAfter() {
        #expect(asked(of: pieces) { $0 == pieces[0] ? "一句話。" : nil } == pieces)
        #expect(typed("一句話。", nil, across: "一句話，") == "一句話。")
        #expect(typed(nil, "一句話。", across: "一句話，") == "一句話。")
        #expect(typed(nil, nil, across: nil).isEmpty)
    }

    @Test("a silent piece in the middle is passed over, and the cut before it is asked about")
    func silenceBetween() {
        let three = [0..<580, 580..<1160, 1160..<1500]
        let segments = LongRecording.segments(of: three, sampleRate: rate) { range in
            switch range {
            case three[0]: "我昨天讀完了這本書。"
            case three[1]: nil
            case three[2]: "後來想到一件事。"
            // Quiet for the six seconds after the cut, so the engine closes it again.
            case 500..<640: "昨天讀完了這本書。"
            default: "不該問的"
            }
        }
        #expect(segments.map(\.text) == ["我昨天讀完了這本書。", "後來想到一件事。"])
        #expect(segments.map(\.start) == [0, 116])
        #expect(segments.map(\.end) == [58, 150])
    }

    @Test("every cut is mended, not only the first")
    func everyCut() {
        let three = [0..<580, 580..<1160, 1160..<1500]
        let segments = LongRecording.segments(of: three, sampleRate: rate) { range in
            switch range {
            case three[0]: "第一段說到一半。"
            case three[1]: "接著是第二段。"
            case three[2]: "最後是第三段。"
            case 500..<640: "第一段說到一半，接著是"
            case 1080..<1220: "接著是第二段，最後是"
            default: "不該問的"
            }
        }
        #expect(
            LongRecording.text(of: segments, language: "zh") == "第一段說到一半，接著是第二段，最後是第三段。")
    }

    @Test("what the engine throws is passed on, from a piece and from a cut")
    func failures() {
        struct Stopped: Error {}
        #expect(throws: Stopped.self) {
            try LongRecording.segments(of: pieces, sampleRate: rate) { _ in throw Stopped() }
        }
        #expect(throws: Stopped.self) {
            try LongRecording.segments(of: pieces, sampleRate: rate) { range in
                if range == across { throw Stopped() }
                return "一句話。"
            }
        }
    }

    // MARK: - Joining

    @Test("two English words that meet at a cut are not written as one")
    func latinWords() {
        #expect(
            typed("我想先裝 Visual。", "Studio 再說。", across: "想先裝 Visual Studio 再說")
                == "我想先裝 Visual Studio 再說。")
        // A Chinese character on either side needs no space here; the rules see to that.
        #expect(typed("我想先裝。", "Studio 再說。", across: "我想先裝 Studio 再說") == "我想先裝Studio 再說。")
        #expect(typed("這是第3。", "版。", across: "這是第3版") == "這是第3版。")
    }

    @Test("a language written with spaces has one at a cut")
    func spacedLanguage() {
        #expect(
            typed(
                "I read the first part.", "and then the second.",
                across: "read the first part, and then the", language: "en")
                == "I read the first part, and then the second.")
    }
}
