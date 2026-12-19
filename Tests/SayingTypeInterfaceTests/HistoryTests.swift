import AppKit
import SayingTypeCore
import SwiftUI
import Testing

@testable import SayingTypeInterface

/// Sentences for drawing the history window and for saying what it reads from them.
@MainActor
enum HistorySamples {

    static let noon = Date(timeIntervalSince1970: 1_800_000_000)

    static let clock: DateFormatter = {
        let clock = DateFormatter()
        clock.dateFormat = "HH:mm"
        clock.timeZone = TimeZone(identifier: "Asia/Taipei")
        return clock
    }()

    /// Applies edits given from the left, last one first, so each one's offsets are those
    /// of the text as it was written.
    static func annotated(_ raw: String, _ edits: [(Range<Int>, String, Edit)]) throws
        -> AnnotatedText
    {
        var text = AnnotatedText(raw: raw)
        for (range, replacement, edit) in edits.reversed() {
            try text.replace(range, with: replacement, edit: edit)
        }
        return text
    }

    private static let script = Edit(layer: .script)
    private static func term(_ category: String) -> Edit {
        Edit(layer: .dictionary, category: category)
    }
    private static func rule(_ id: String) -> Edit { Edit(layer: .rule, ruleID: id) }

    /// As an engine that writes Simplified returned it: converted, two titles bracketed,
    /// the word between them changed by a rule, a comma widened and two spaces added.
    static func fromSimplified() throws -> AnnotatedText {
        try annotated(
            "我读奥德赛跟鼠疫的时候,用WhisperKit记下来",
            [
                (1..<2, "讀", script),
                (2..<5, "《奧德賽》", term("books")),
                (5..<6, "和", rule("conjunction.between-book-titles")),
                (6..<8, "《鼠疫》", term("books")),
                (9..<10, "時", script),
                (11..<12, "，", rule("punctuation.comma")),
                (13..<13, " ", rule("spacing.han-then-latin")),
                (23..<23, " ", rule("spacing.latin-then-han")),
                (23..<24, "記", script),
                (25..<26, "來", script),
            ])
    }

    /// A name put right by its sound, and another only guessed at.
    static func bySound() throws -> AnnotatedText {
        var text = try annotated(
            "卡妙寫的那本書我在歐迪西之後才讀",
            [
                (
                    0..<2, "卡繆",
                    Edit(layer: .dictionary, category: "people", certainty: .phonetic(score: 0.9))
                )
            ])
        text.suggest(
            9..<12, proposed: "《奧德賽》",
            edit: Edit(
                original: "歐迪西", layer: .dictionary, category: "books",
                certainty: .suggested(score: 0.7)))
        return text
    }

    /// A sound made while thinking, written by the engine twice and dropped by the rule
    /// that a person asks for.
    static func withHesitations() throws -> AnnotatedText {
        try annotated(
            "嗯，那就明天再說，呃，先這樣。",
            [
                (0..<2, "", rule(Rule.hesitationClause)),
                (9..<11, "", rule(Rule.hesitationClause)),
            ])
    }

    static func history() throws -> DictationHistory {
        var history = DictationHistory()
        let hesitant = try withHesitations()
        history.add(
            hesitant.rendered, at: noon.addingTimeInterval(-40), reachedCursor: true,
            recognised: hesitant.original, result: hesitant)
        history.add(
            "今天先到這裡。", at: noon, reachedCursor: true, recognised: "今天先到這裡。",
            result: AnnotatedText(raw: "今天先到這裡。"))
        let sound = try bySound()
        history.add(
            sound.rendered, at: noon.addingTimeInterval(95), reachedCursor: false,
            recognised: sound.original, result: sound)
        let simplified = try fromSimplified()
        history.add(
            simplified.rendered, at: noon.addingTimeInterval(260), reachedCursor: true,
            recognised: simplified.original, result: simplified)
        return history
    }

    static func lesson(_ heard: String, _ meant: String) throws -> TaughtTerms.Lesson {
        try TaughtTerms.lesson(heard: heard, meant: meant).get()
    }
}

@Suite("The history window")
@MainActor
struct HistoryRowTests {

    private func content(_ position: Int) throws -> HistoryRowContent {
        let entries = try HistorySamples.history().entries
        return HistoryRowContent(entries[position], clock: HistorySamples.clock)
    }

    @Test("lists what the dictionary and the rules decided, and counts the rest")
    func decisionsAndRoutine() throws {
        let row = try content(0)
        #expect(row.text == "我讀《奧德賽》和《鼠疫》的時候，用 WhisperKit 記下來")
        #expect(row.changes.map(\.original) == ["奥德赛", "跟", "鼠疫"])
        #expect(row.changes.map(\.written) == ["《奧德賽》", "和", "《鼠疫》"])
        #expect(row.changes.map(\.tag) == ["字典", "規則", "字典"])
        #expect(row.changes.map(\.source) == ["books", "conjunction.between-book-titles", "books"])
        #expect(row.routine == "簡體轉繁體 4 處・標點 1 處・空格 2 處")
        #expect(row.heard == "我读奥德赛跟鼠疫的时候,用WhisperKit记下来")
        #expect(row.reachedCursor)
        #expect(row.suggestions.isEmpty)
    }

    @Test("a change made by sound says so, and a guess is kept apart from what was done")
    func soundAndGuesses() throws {
        let row = try content(1)
        #expect(row.changes.map(\.tag) == ["字典・音近"])
        #expect(row.suggestions.map(\.original) == ["歐迪西"])
        #expect(row.suggestions.map(\.written) == ["《奧德賽》"])
        #expect(!row.reachedCursor)
        #expect(row.routine.isEmpty)
    }

    @Test("what a rule took out is listed with nothing written in its place")
    func removals() throws {
        let row = try content(3)
        #expect(row.text == "那就明天再說，先這樣。")
        #expect(row.heard == "嗯，那就明天再說，呃，先這樣。")
        #expect(row.changes.map(\.original) == ["嗯，", "呃，"])
        #expect(row.changes.map(\.written) == ["", ""])
        #expect(row.changes.map(\.tag) == ["規則", "規則"])
        #expect(row.routine.isEmpty)
    }

    @Test("a sentence nothing was done to shows only itself")
    func untouched() throws {
        let row = try content(2)
        #expect(row.changes.isEmpty)
        #expect(row.suggestions.isEmpty)
        #expect(row.routine.isEmpty)
        #expect(row.heard == nil)
    }

    @Test("a sentence kept as text alone is still a row")
    func textAlone() {
        var history = DictationHistory()
        history.add("只有文字", at: HistorySamples.noon, reachedCursor: true)
        let row = HistoryRowContent(history.entries[0], clock: HistorySamples.clock)
        #expect(row.text == "只有文字")
        #expect(row.changes.isEmpty)
        #expect(row.heard == nil)
    }

    @Test("the form says what a lesson would do before it is kept")
    func wordsUnderTheForm() throws {
        let lesson = try HistorySamples.lesson("歐迪西", "《奧德賽》")
        func words(_ trial: HistoryModel.Trial?, typed: String = "《奧德賽》", inUse: Bool = true)
            -> String
        {
            HistoryRow.words(for: trial, typed: typed, dictionaryIsInUse: inUse)
        }
        #expect(words(nil).contains("以後每次聽到都會改"))
        #expect(words(.ready(lesson, sentence: "我在《奧德賽》之後才讀")) == "這一句會變成：我在《奧德賽》之後才讀")
        #expect(words(.ready(lesson, sentence: nil)).contains("這一句裡沒有「歐迪西」"))
        // The dictionary had its own spelling for what was typed, and the person is told.
        let adopted = words(.ready(lesson, sentence: "好"), typed: " 奧德賽 ")
        #expect(adopted == "字典裡這個詞寫作「《奧德賽》」，會照這個寫。\n這一句會變成：好")
        #expect(words(.ready(lesson, sentence: "好"), inUse: false).contains("不套用字典的模式"))
        #expect(words(.refused(.tooShort)) == TaughtTerms.Refusal.tooShort.words)
        #expect(words(.unavailable("讀不進來")) == "讀不進來")
    }

    @Test(
        "every refusal a person can meet has words",
        arguments: [
            TaughtTerms.Refusal.same, .tooShort, .isATerm("卡繆"), .alreadyKnown("卡繆"),
        ])
    func refusalsHaveWords(refusal: TaughtTerms.Refusal) {
        #expect(!refusal.words.isEmpty)
        #expect(HistoryRow.isRefusal(.refused(refusal)))
    }

    @Test("a refusal that names a term quotes it")
    func refusalsNameTheTerm() {
        #expect(TaughtTerms.Refusal.isATerm("卡繆").words.contains("「卡繆」"))
        #expect(TaughtTerms.Refusal.alreadyKnown("《奧德賽》").words.contains("「《奧德賽》」"))
    }

    @Test("drawing a row again does not try its lesson again")
    func trialsAreRemembered() throws {
        let model = HistoryModel()
        let entry = try HistorySamples.history().entries[0]
        var asked = 0
        model.tryLesson = { _, _, _ in
            asked += 1
            return .refused(.same)
        }
        _ = model.trial(heard: "甲乙", meant: "丙丁", on: entry)
        _ = model.trial(heard: "甲乙", meant: "丙丁", on: entry)
        #expect(asked == 1)
        _ = model.trial(heard: "甲乙", meant: "丙戊", on: entry)
        #expect(asked == 2)
        // A lesson that was kept changes what the next trial would find.
        model.forgetTrial()
        _ = model.trial(heard: "甲乙", meant: "丙戊", on: entry)
        #expect(asked == 3)
    }
}
