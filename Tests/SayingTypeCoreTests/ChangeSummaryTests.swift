import Foundation
import Testing

@testable import SayingTypeCore

private let shippedRules = repositoryRoot.appendingPathComponent("rules")
private let shippedDictionary = repositoryRoot.appendingPathComponent("dictionary")

@Suite("What was done to a sentence")
struct ChangeSummaryTests {

    private func pipeline(rules: [Rule] = []) throws -> Pipeline {
        let shipped = try Pipeline.load(
            mode: .correct, profile: "writing", dictionaries: ["global", "books", "people", "ai"],
            dictionaryDirectory: shippedDictionary, ruleDirectory: shippedRules)
        guard !rules.isEmpty else { return shipped }
        return Pipeline(
            mode: .correct, resolver: shipped.resolver,
            ruleEngine: RuleEngine(
                ruleSet: shipped.ruleEngine.ruleSet.merged(with: RuleSet(rules: rules))))
    }

    private typealias Change = ChangeSummary.Change

    @Test("the names the dictionary put right and the word a rule changed are listed in order")
    func decisionsAreListed() throws {
        let summary = ChangeSummary(try pipeline().run("我昨天讀奧德賽跟鼠疫，卡謬寫的"))
        #expect(
            summary.changes == [
                Change(original: "奧德賽", written: "《奧德賽》", layer: .dictionary, source: "books"),
                Change(
                    original: "跟", written: "和", layer: .rule,
                    source: "conjunction.between-book-titles"),
                Change(original: "鼠疫", written: "《鼠疫》", layer: .dictionary, source: "books"),
                Change(original: "卡謬", written: "卡繆", layer: .dictionary, source: "people"),
            ])
        #expect(summary.routine.isEmpty)
        #expect(summary.suggestions.isEmpty)
    }

    @Test("a space taken out is counted with the spaces put in, and what was heard is kept")
    func removedSpacesAreCounted() throws {
        let result = try pipeline().run("你好 ，世界  和平")
        #expect(result.rendered == "你好，世界 和平")
        #expect(result.original == "你好 ，世界  和平")
        let summary = ChangeSummary(result)
        #expect(summary.changes.isEmpty)
        #expect(summary.routine == [.spacing: 2])
    }

    @Test("what is done the same way in every sentence is counted and not listed")
    func routineIsCounted() throws {
        // As an engine that writes Simplified returns it, half-width comma and all.
        let result = try pipeline().run("我读奥德赛跟鼠疫的时候,用WhisperKit记下来")
        #expect(result.rendered == "我讀《奧德賽》和《鼠疫》的時候，用 WhisperKit 記下來")
        let summary = ChangeSummary(result)
        #expect(
            summary.changes.map(\.written) == ["《奧德賽》", "和", "《鼠疫》"])
        // The title is shown as made from what the engine wrote, whole.
        #expect(summary.changes.first?.original == "奥德赛")
        #expect(summary.routine == [.script: 4, .punctuation: 1, .spacing: 2])
    }

    @Test("a sentence nothing was done to has nothing to say")
    func untouched() throws {
        let summary = ChangeSummary(try pipeline().run("這句話沒有要改的。"))
        #expect(summary.isEmpty)
    }

    @Test("what was heard is given in Traditional, and only when a word was changed")
    func heardBesideWritten() throws {
        let pipeline = try Pipeline.load(
            mode: .correct, profile: "writing", dictionaries: ["global", "books", "people", "ai"],
            dictionaryDirectory: shippedDictionary, ruleDirectory: shippedRules,
            enabledRules: [Rule.finalFullStop])
        func heard(_ raw: String) throws -> String? {
            pipeline.heard(raw, asWritten: try pipeline.run(raw).rendered)
        }
        // As Qwen3-ASR writes it: converted throughout, its full stop left off, and no
        // word of it changed.
        #expect(try pipeline.run("我们昨天见过面。").rendered == "我們昨天見過面")
        #expect(try heard("我们昨天见过面。") == nil)
        // A title put right, against what was heard and not against the engine's script.
        #expect(try heard("我昨天读奥德赛。") == "我昨天讀奧德賽。")
        // An engine that writes Traditional: its own text, as before.
        #expect(try heard("我昨天讀奧德賽") == "我昨天讀奧德賽")
        #expect(try heard("這句話沒有要改的") == nil)
    }

    @Test("a term said the way it is written is not a change")
    func alreadyCanonical() throws {
        let summary = ChangeSummary(try pipeline().run("卡繆寫了《鼠疫》"))
        #expect(summary.isEmpty)
    }

    @Test("a person's own rule changes a word, so it is listed whatever it is called")
    func personalRulesAreListed() throws {
        let rule = Rule(
            id: "spacing-looking.but-mine", match: RulePattern(regex: "(明天)在(見)"),
            replace: "$1再$2")
        let summary = ChangeSummary(try pipeline(rules: [rule]).run("我們明天在見"))
        #expect(
            summary.changes == [
                Change(
                    original: "在", written: "再", layer: .rule,
                    source: "spacing-looking.but-mine")
            ])
    }

    @Test("what was thought of and not done is kept apart from what was done")
    func suggestions() throws {
        var text = AnnotatedText(raw: "他讀卡妙的書")
        text.suggest(
            2..<4, proposed: "卡繆",
            edit: Edit(
                original: "卡妙", layer: .dictionary, category: "people",
                certainty: .suggested(score: 0.8)))
        let summary = ChangeSummary(text)
        #expect(summary.changes.isEmpty)
        #expect(
            summary.suggestions == [
                Change(original: "卡妙", written: "卡繆", layer: .dictionary, source: "people")
            ])
        #expect(!summary.isEmpty)
    }
}

@Suite("What the history keeps of a sentence")
struct HistoryDetailTests {

    private let noon = Date(timeIntervalSince1970: 1_800_000_000)

    @Test("what the engine wrote and what was done to it stay with the sentence")
    func keepsTheResult() throws {
        var result = AnnotatedText(raw: "我讀奧德賽")
        try result.replace(
            2..<5, with: "《奧德賽》", edit: Edit(layer: .dictionary, category: "books"))
        var history = DictationHistory()
        history.add(
            result.rendered, at: noon, reachedCursor: true, recognised: "我读奥德赛",
            result: result)
        let entry = try #require(history.entries.first)
        #expect(entry.recognised == "我读奥德赛")
        #expect(entry.result == result)
        #expect(ChangeSummary(try #require(entry.result)).changes.map(\.written) == ["《奧德賽》"])
    }

    @Test("a sentence kept as text alone is still a sentence")
    func textAlone() throws {
        var history = DictationHistory()
        history.add("只有文字", at: noon, reachedCursor: false)
        let entry = try #require(history.entries.first)
        #expect(entry.recognised.isEmpty)
        #expect(entry.result == nil)
    }

    @Test("more is kept than a menu can list")
    func keepsMoreThanTheMenuShows() {
        var history = DictationHistory()
        for number in 1...150 {
            history.add("第\(number)句", at: noon, reachedCursor: true)
        }
        #expect(history.entries.count == 100)
        #expect(history.entries.first?.text == "第150句")
        #expect(DictationHistory.menuLength < history.capacity)
    }
}
