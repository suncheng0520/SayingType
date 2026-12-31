import Foundation
import Testing

@testable import SayingTypeCore

/// An engine that answers from a script and remembers what it was asked.
private actor ScriptedEngine: TranscriptionEngine {
    nonisolated let identifier = "scripted"
    var state: EngineState { .ready }
    /// The length, in samples, of every recording it was given, in order.
    private(set) var asked: [Int] = []
    private let answer: @Sendable (_ samples: [Float], _ attempt: Int) throws -> String

    init(_ answer: @escaping @Sendable (_ samples: [Float], _ attempt: Int) throws -> String) {
        self.answer = answer
    }

    func prepare(progress: @Sendable @escaping (Double) -> Void) async throws {}

    func transcribe(audio: [Float], context: RecognitionContext) async throws -> Transcript {
        asked.append(audio.count)
        return Transcript(text: try answer(audio, asked.count))
    }

    func transcribe(audioFile: URL, context: RecognitionContext) async throws -> Transcript {
        throw TranscriptionError.notPrepared
    }
}

private actor Collector {
    private(set) var texts: [String] = []
    func add(_ text: String) { texts.append(text) }
}

/// A recording that grows by a fixed amount every time it is asked for.
private actor GrowingRecording {
    private var count = 0
    private let step: Int
    init(step: Int) { self.step = step }

    func recorded(from offset: Int) -> [Float] {
        count += step
        return [Float](repeating: 0.5, count: max(0, count - offset))
    }
}

/// Sound of a given length in seconds, at a rate of 1,000 samples a second so that the
/// numbers in these tests can be read.
private func sound(_ seconds: Double, quietFrom: Double? = nil, quietFor: Double = 0.4) -> [Float] {
    var samples = [Float](repeating: 0.5, count: Int(seconds * 1000))
    if let quietFrom {
        for index in Int(quietFrom * 1000)..<Int((quietFrom + quietFor) * 1000) {
            samples[index] = 0
        }
    }
    return samples
}

private let pace = LivePreview.Pace(
    firstAfter: 0.5, every: 0.25, longestTail: 10, keptOpen: 3, sampleRate: 1000)

@Suite("Showing the words while they are said")
struct LivePreviewTests {

    // MARK: - When to ask

    @Test("nothing is asked before there is enough to be a word")
    func tooSoon() async throws {
        let engine = ScriptedEngine { _, _ in "不該問" }
        var preview = LivePreview(pace: pace)
        let text = try await preview.advance(
            unsettled: sound(0.49), engine: engine, context: RecognitionContext())
        #expect(text == nil)
        #expect(await engine.asked.isEmpty)
    }

    @Test("the first attempt comes once enough has been recorded")
    func firstAttempt() async throws {
        let engine = ScriptedEngine { _, _ in "我昨天" }
        var preview = LivePreview(pace: pace)
        let text = try await preview.advance(
            unsettled: sound(0.5), engine: engine, context: RecognitionContext())
        #expect(text == "我昨天")
        #expect(await engine.asked == [500])
    }

    @Test("the engine is not asked again until more has been said")
    func waitsForNewSound() async throws {
        let engine = ScriptedEngine { samples, _ in "\(samples.count)" }
        var preview = LivePreview(pace: pace)
        let context = RecognitionContext()
        #expect(
            try await preview.advance(unsettled: sound(1.0), engine: engine, context: context)
                == "1000")
        #expect(
            try await preview.advance(unsettled: sound(1.0), engine: engine, context: context)
                == nil)
        #expect(
            try await preview.advance(unsettled: sound(1.24), engine: engine, context: context)
                == nil)
        #expect(
            try await preview.advance(unsettled: sound(1.25), engine: engine, context: context)
                == "1250")
        #expect(await engine.asked == [1000, 1250])
    }

    @Test("an engine does not preview unless it says it can")
    func notOfferedByDefault() {
        #expect(!ScriptedEngine { _, _ in "" }.previewsWhileSpeaking)
    }

    // MARK: - What comes back

    @Test("an engine that heard nothing gives empty text, not an error")
    func nothingHeard() async throws {
        let engine = ScriptedEngine { _, _ in throw TranscriptionError.emptyResult }
        var preview = LivePreview(pace: pace)
        let text = try await preview.advance(
            unsettled: sound(1), engine: engine, context: RecognitionContext())
        #expect(text == "")
    }

    @Test("any other failure of the engine is passed on")
    func failurePassesOn() async {
        let engine = ScriptedEngine { _, _ in throw TranscriptionError.underlying("壞了") }
        var preview = LivePreview(pace: pace)
        await #expect(throws: TranscriptionError.self) {
            try await preview.advance(
                unsettled: sound(1), engine: engine, context: RecognitionContext())
        }
    }

    @Test("cancellation is passed on, so the caller can stop")
    func cancellationPassesOn() async {
        let engine = ScriptedEngine { _, _ in throw CancellationError() }
        var preview = LivePreview(pace: pace)
        await #expect(throws: CancellationError.self) {
            try await preview.advance(
                unsettled: sound(1), engine: engine, context: RecognitionContext())
        }
    }

    @Test(
        "the full stop an engine closes an unfinished sentence with is not shown",
        arguments: [
            ("我昨天讀奧德賽。", "我昨天讀奧德賽"),
            ("Hello there.", "Hello there"),
            ("  你好。\n", "你好"),
            ("真的嗎？", "真的嗎？"),
            ("等等...", "等等..."),
            ("然後……", "然後……"),
            ("好，", "好，"),
            ("。", ""),
            ("", ""),
        ])
    func closingStop(heard: String, shown: String) {
        #expect(LivePreview.unfinished(heard) == shown)
    }

    @Test("only the last full stop goes; the ones inside the text stay")
    func innerStopsStay() async throws {
        let engine = ScriptedEngine { _, _ in "第一句。第二句。" }
        var preview = LivePreview(pace: pace)
        let text = try await preview.advance(
            unsettled: sound(2), engine: engine, context: RecognitionContext())
        #expect(text == "第一句。第二句")
    }

    // MARK: - Long recordings

    @Test("a short recording is decoded whole every time, and nothing is settled")
    func shortIsWhole() async throws {
        let engine = ScriptedEngine { samples, _ in "\(samples.count)" }
        var preview = LivePreview(pace: pace)
        _ = try await preview.advance(
            unsettled: sound(10), engine: engine, context: RecognitionContext())
        #expect(preview.settledCount == 0)
        #expect(preview.settledText.isEmpty)
        #expect(await engine.asked == [10_000])
    }

    @Test("past the limit, the beginning is decoded once more and then kept")
    func settlesTheBeginning() async throws {
        let engine = ScriptedEngine { _, attempt in attempt == 1 ? "前半。" : "後半。" }
        var preview = LivePreview(pace: pace)
        // Twelve seconds, with a pause from 5.0 s to 5.4 s.
        let recording = sound(12, quietFrom: 5)
        let text = try await preview.advance(
            unsettled: recording, engine: engine, context: RecognitionContext())

        // The cut is in the pause, so the two halves the engine saw add up to the whole.
        #expect((5000...5400).contains(preview.settledCount))
        #expect(await engine.asked == [preview.settledCount, 12_000 - preview.settledCount])
        // The full stop is the engine closing what it was given, and says nothing. With
        // no earlier attempt to go by, a pause is written as a comma.
        #expect(preview.settledText == "前半，")
        #expect(text == "前半，後半")
    }

    // MARK: - Where two pieces meet

    /// Ten seconds heard whole, then twelve, of which the first five are settled.
    private func settling(
        whole: String, piece: String, rest: String
    ) async throws -> String? {
        let engine = ScriptedEngine { _, attempt in [whole, piece, rest][attempt - 1] }
        var preview = LivePreview(pace: pace)
        let context = RecognitionContext()
        let recording = sound(12, quietFrom: 5)
        _ = try await preview.advance(
            unsettled: Array(recording[..<10_000]), engine: engine, context: context)
        #expect(preview.settledCount == 0)
        return try await preview.advance(unsettled: recording, engine: engine, context: context)
    }

    @Test("a pause in the middle of a sentence does not become a full stop")
    func pauseInASentence() async throws {
        // The person stopped to think after 的時候. Heard whole, it is one sentence.
        let text = try await settling(
            whole: "這本書，我昨天讀的時候想到一件事。",
            piece: "這本書，我昨天讀的時候。",
            rest: "想到一件事，後來就忘了。")
        #expect(text == "這本書，我昨天讀的時候想到一件事，後來就忘了")
    }

    @Test("the mark at the join is the one the engine wrote when it heard both sides")
    func markFromTheWhole() async throws {
        #expect(
            try await settling(
                whole: "我昨天讀了奧德賽，今天讀鼠疫。", piece: "我昨天讀了奧德賽。", rest: "今天讀鼠疫。")
                == "我昨天讀了奧德賽，今天讀鼠疫")
        #expect(
            try await settling(
                whole: "我昨天讀了奧德賽。今天讀。", piece: "我昨天讀了奧德賽。", rest: "今天讀鼠疫跟異鄉人。")
                == "我昨天讀了奧德賽。今天讀鼠疫跟異鄉人")
    }

    @Test(
        "the place is found by the piece's last words, though the two attempts differ",
        arguments: [
            // Agreeing throughout, and running straight on.
            ("我想這本書。", "我想這本書明天再讀。", "我想這本書"),
            // An earlier word heard differently.
            ("我決得這本書。", "我覺得這本書，明天再讀。", "我決得這本書，"),
            // A word more in one than in the other.
            ("嗯我覺得這本書。", "我覺得這本書。明天再讀。", "嗯我覺得這本書。"),
            // Nothing said since: the earlier attempt closed it too.
            ("明天再讀一次。", "明天再讀一次。", "明天再讀一次。"),
            // The mark stands after the bracket a title closes with.
            ("我昨天讀《奧德賽》。", "我昨天讀《奧德賽》，今天讀。", "我昨天讀《奧德賽》，"),
            ("我昨天讀奧德賽。", "我昨天讀《奧德賽》。今天讀。", "我昨天讀奧德賽。"),
            // An opening bracket belongs to what follows.
            ("我昨天讀。", "我昨天讀《奧德賽》。", "我昨天讀"),
            // Not the same words at all, so nothing to go by.
            ("完全不一樣的話。", "我覺得這本書明天再讀。", "完全不一樣的話，"),
            ("", "我覺得。", ""),
            ("前半。", "", "前半，"),
            ("the first part.", "the first part and the second.", "the first part"),
            ("the first part.", "something else entirely.", "the first part,"),
            // Not a full stop, so it was heard and it stays.
            ("真的嗎？", "真的嗎我不知道。", "真的嗎？"),
            ("然後……", "然後我就走了。", "然後……"),
        ])
    func joins(piece: String, earlier: String, settled: String) {
        #expect(LivePreview.settled(piece, within: earlier) == settled)
    }

    @Test("two English words that meet at the join are not shown as one")
    func latinWordsAtTheJoin() async throws {
        #expect(
            try await settling(
                whole: "我想先裝 Visual Studio 再說。", piece: "我想先裝 Visual。", rest: "Studio 再說。")
                == "我想先裝 Visual Studio 再說")
    }

    @Test("a repeated phrase is matched where the piece ends, not where it first occurs")
    func repeatedWords() {
        // 這本書的結尾 is said twice; the piece ends at the second.
        let earlier = "這本書的結尾，我說這本書的結尾我想再讀一次。"
        #expect(
            LivePreview.settled("這本書的結尾，我說這本書的結尾。", within: earlier)
                == "這本書的結尾，我說這本書的結尾")
        #expect(LivePreview.settled("這本書的結尾。", within: earlier) == "這本書的結尾，")
    }

    @Test("what was settled is not decoded again")
    func settledStaysSettled() async throws {
        let engine = ScriptedEngine { samples, attempt in attempt == 1 ? "前半。" : "\(samples.count)"
        }
        var preview = LivePreview(pace: pace)
        let context = RecognitionContext()
        let recording = sound(14, quietFrom: 5)
        _ = try await preview.advance(
            unsettled: Array(recording[..<12_000]), engine: engine, context: context)
        let settled = preview.settledCount

        // The caller now passes only what follows the settled part.
        let text = try await preview.advance(
            unsettled: Array(recording[settled...]), engine: engine, context: context)
        #expect(preview.settledCount == settled)
        #expect(text == "前半，\(14_000 - settled)")
        #expect(await engine.asked.last == 14_000 - settled)
    }

    @Test("a long recording is settled again and again, and no attempt grows without limit")
    func keepsSettling() async throws {
        let engine = ScriptedEngine { samples, _ in "\(samples.count)" }
        var preview = LivePreview(pace: pace)
        let context = RecognitionContext()
        // A minute of sound with a pause every four seconds.
        var recording = sound(60)
        for second in stride(from: 4, to: 60, by: 4) {
            for index in (second * 1000)..<(second * 1000 + 300) { recording[index] = 0 }
        }
        var heard = 500
        while heard <= recording.count {
            _ = try await preview.advance(
                unsettled: Array(recording[preview.settledCount..<heard]), engine: engine,
                context: context)
            heard += 500
        }
        #expect(preview.settledCount > 45_000)
        // Never more than the limit plus one step of new sound.
        #expect(await engine.asked.allSatisfy { $0 <= 10_500 })
    }

    @Test("the end of the recording is always left open")
    func leavesTheEndOpen() {
        // Quietest at the very end, which is too recent to settle.
        let recording = sound(12, quietFrom: 11.5)
        let cut = LivePreview.settlingPoint(in: recording, pace: pace)
        #expect(cut <= 12_000 - 3000)
        #expect(cut >= 12_000 / 4)
    }

    @Test("in unbroken sound a cut is still made, and still leaves the end open")
    func cutsWithoutAPause() {
        let cut = LivePreview.settlingPoint(in: sound(12), pace: pace)
        #expect(cut > 0)
        #expect(cut <= 12_000 - 3000)
    }

    @Test("pieces are joined with a space only where the language uses them")
    func joining() async throws {
        let engine = ScriptedEngine { _, attempt in attempt == 1 ? "first part." : "second part." }
        var preview = LivePreview(pace: pace, language: "en")
        let text = try await preview.advance(
            unsettled: sound(12, quietFrom: 5), engine: engine, context: RecognitionContext())
        #expect(text == "first part, second part")
    }

    @Test(
        "languages written without spaces are joined without one",
        arguments: [
            ("zh", ""), ("zh-TW", ""), ("ja", ""), ("yue", ""), ("th", ""), ("en", " "),
            ("fr-CA", " "),
        ])
    func separators(language: String, separator: String) {
        #expect(Transcript.separator(for: language) == separator)
    }

    // MARK: - Running

    @Test("each new text is shown once, in order, until cancelled", .timeLimit(.minutes(1)))
    func runsUntilCancelled() async throws {
        let engine = ScriptedEngine { samples, _ in "\(samples.count)" }
        let recording = GrowingRecording(step: 300)
        let shown = Collector()
        let task = Task {
            await LivePreview.run(
                engine: engine, context: RecognitionContext(), pace: pace,
                checkingEvery: .milliseconds(1),
                recorded: { await recording.recorded(from: $0) },
                show: { await shown.add($0) })
        }
        while await shown.texts.count < 4 { try await Task.sleep(for: .milliseconds(2)) }
        task.cancel()
        await task.value

        let texts = await shown.texts
        #expect(texts.count >= 4)
        // Growing, so in order, and never the same text twice running.
        #expect(texts == texts.sorted { (Int($0) ?? 0) < (Int($1) ?? 0) })
        #expect(Set(texts).count == texts.count)
        try await Task.sleep(for: .milliseconds(30))
        #expect(await shown.texts.count == texts.count)
    }

    @Test("a text that has not changed is not shown again", .timeLimit(.minutes(1)))
    func unchangedIsNotRepeated() async throws {
        let engine = ScriptedEngine { _, attempt in attempt < 4 ? "一樣" : "變了" }
        let recording = GrowingRecording(step: 300)
        let shown = Collector()
        let task = Task {
            await LivePreview.run(
                engine: engine, context: RecognitionContext(), pace: pace,
                checkingEvery: .milliseconds(1),
                recorded: { await recording.recorded(from: $0) },
                show: { await shown.add($0) })
        }
        while await shown.texts.count < 2 { try await Task.sleep(for: .milliseconds(2)) }
        task.cancel()
        await task.value
        #expect(await shown.texts == ["一樣", "變了"])
    }

    @Test("when the engine fails the preview ends, quietly", .timeLimit(.minutes(1)))
    func endsWhenTheEngineFails() async {
        let engine = ScriptedEngine { _, attempt in
            if attempt == 2 { throw TranscriptionError.underlying("壞了") }
            return "好的"
        }
        let recording = GrowingRecording(step: 300)
        let shown = Collector()
        // Not cancelled: it has to return of its own accord.
        await LivePreview.run(
            engine: engine, context: RecognitionContext(), pace: pace,
            checkingEvery: .milliseconds(1),
            recorded: { await recording.recorded(from: $0) },
            show: { await shown.add($0) })
        #expect(await shown.texts == ["好的"])
    }

    // MARK: - Fitting on screen

    @Test("text that fits is shown as it is")
    func fits() {
        #expect(LivePreview.ending(of: "我昨天讀《奧德賽》", columns: 18) == "我昨天讀《奧德賽》")
        #expect(LivePreview.ending(of: "WhisperKit", columns: 10) == "WhisperKit")
        #expect(LivePreview.ending(of: "", columns: 10) == "")
    }

    @Test("text that does not fit loses its beginning, with a mark to say so")
    func keepsTheEnd() {
        // Ten Han characters are twenty columns; twelve columns hold the mark and five.
        #expect(LivePreview.ending(of: "一二三四五六七八九十", columns: 12) == "…六七八九十")
        #expect(LivePreview.ending(of: "abcdefghij", columns: 6) == "…ghij")
    }

    @Test("a Han character takes two columns and a Latin letter one")
    func widths() {
        #expect(LivePreview.columns(of: "讀") == 2)
        #expect(LivePreview.columns(of: "，") == 2)
        #expect(LivePreview.columns(of: "《") == 2)
        #expect(LivePreview.columns(of: "あ") == 2)
        #expect(LivePreview.columns(of: "a") == 1)
        #expect(LivePreview.columns(of: "7") == 1)
        #expect(LivePreview.columns(of: " ") == 1)
        // Six columns of room after the mark: "跑" and "本地" would need more with "AI".
        #expect(LivePreview.ending(of: "我用AI跑本地模型", columns: 10) == "…本地模型")
    }

    @Test(
        "what is shown never takes more room than it was given",
        arguments: [1, 2, 3, 7, 12, 40, 88])
    func neverOverflows(columns: Int) {
        let text = "我在用 Ollama 跑本地模型，也試過 WhisperKit 跟 ComfyUI，速度比我想像中快很多。"
        let shown = LivePreview.ending(of: text, columns: columns)
        let width = shown.reduce(0) { $0 + LivePreview.columns(of: $1) }
        // The mark is counted as two columns, whatever the font makes of it.
        #expect(width + (shown.hasPrefix("…") ? 1 : 0) <= max(columns, 2))
        #expect(text.hasSuffix(shown.hasPrefix("…") ? String(shown.dropFirst()) : shown))
    }

    @Test("line breaks become spaces, and the cut does not begin with one")
    func lineBreaks() {
        #expect(LivePreview.ending(of: "第一行\n第二行", columns: 20) == "第一行 第二行")
        #expect(LivePreview.ending(of: "hello world again", columns: 8) == "…again")
    }

    @Test("a cut does not leave the tail of a Latin word, unless that is all there is")
    func wholeWords() {
        // Twelve columns after the mark would reach back to "fyUI running".
        #expect(LivePreview.ending(of: "keep ComfyUI running", columns: 14) == "…running")
        #expect(LivePreview.ending(of: "我用WhisperKit聽寫", columns: 12) == "…聽寫")
        // One long word: its end is better than nothing.
        #expect(LivePreview.ending(of: "abcdefghij", columns: 6) == "…ghij")
        // Han characters have no words to keep whole.
        #expect(LivePreview.ending(of: "一二三四五六七八九十", columns: 8) == "…八九十")
    }

    @Test("no room at all shows nothing")
    func noRoom() {
        #expect(LivePreview.ending(of: "任何文字", columns: 0) == "")
        #expect(LivePreview.ending(of: "任何文字", columns: -3) == "")
    }
}
