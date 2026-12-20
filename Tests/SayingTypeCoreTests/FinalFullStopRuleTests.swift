import Foundation
import Testing

@testable import SayingTypeCore

private let shippedRules = repositoryRoot.appendingPathComponent("rules")
private let shippedDictionary = repositoryRoot.appendingPathComponent("dictionary")

private func pipeline(asking rules: [String] = [], personal: URL? = nil) throws -> Pipeline {
    try Pipeline.load(
        mode: .correct, profile: "writing", dictionaries: ["global", "books", "people", "ai"],
        dictionaryDirectory: shippedDictionary, ruleDirectory: shippedRules,
        userRuleDirectory: personal, enabledRules: rules)
}

/// An engine that closes whatever it is given with a full stop makes three sentences of
/// a thought said in three holds of the key. The rule that leaves that full stop off
/// waits to be asked for, and these hold what it takes and all it leaves.
@Suite("The full stop at the end of what was said")
struct FinalFullStopRuleTests {

    private static let withTheRule = Result { try pipeline(asking: [Rule.finalFullStop]) }

    private func asked() throws -> Pipeline { try Self.withTheRule.get() }

    @Test("is written as heard until somebody asks for the rule")
    func offUntilAskedFor() throws {
        let shipped = try pipeline()
        #expect(try shipped.run("我覺得可以。").rendered == "我覺得可以。")
        let rule = shipped.ruleEngine.ruleSet.rules.first { $0.id == Rule.finalFullStop }
        #expect(rule?.enabled == false)
        #expect(!shipped.ruleEngine.ruleSet.active.map(\.id).contains(Rule.finalFullStop))
    }

    @Test(
        "is left off, and it alone",
        arguments: [
            ("我覺得可以。", "我覺得可以"),
            // Only the last. The others are where sentences ended.
            ("今天很好。明天也是。", "今天很好。明天也是"),
            ("好，那就這樣。", "好，那就這樣"),
            // As the engines write it: half-width, and Simplified.
            ("我覺得可以.", "我覺得可以"),
            ("我觉得可以。", "我覺得可以"),
            // After an English word or a figure it is still the sentence's full stop.
            ("版本是 v1.2。", "版本是 v1.2"),
            ("我在用 WhisperKit。", "我在用 WhisperKit"),
            // A line ending after it changes nothing.
            ("我覺得可以。\n", "我覺得可以\n"),
        ])
    func leftOff(heard: String, written: String) throws {
        #expect(try asked().run(heard).rendered == written)
    }

    @Test(
        "every other ending is kept",
        arguments: [
            // These say something a full stop does not.
            "你明天會來嗎？", "太好了！", "好，",
            // Somebody meant these.
            "然後。。。", "然後……", "然後…",
            // Not the end of what was said.
            "他說「好。」", "（先這樣。）",
            // A period in English may belong to the last word.
            "I think so.", "and so on, etc.",
            // Nothing but a full stop is left as it is, or nothing would be typed.
            "。", "。 ",
            // And no full stop, no change.
            "我覺得可以", "",
        ])
    func kept(heard: String) throws {
        #expect(try asked().run(heard).rendered == heard)
    }

    @Test("a hum before the full stop goes first, where that rule was asked for too")
    func withTheHesitationRule() throws {
        let both = try pipeline(asking: [Rule.hesitationClause, Rule.finalFullStop])
        #expect(try both.run("好，嗯。").rendered == "好")
        #expect(try both.run("嗯，我覺得可以。").rendered == "我覺得可以")
        // Said alone the sound is an answer and is kept, and then so is its full stop:
        // the hesitation rule stood aside, and this one has nothing to do with sounds.
        #expect(try both.run("嗯。").rendered == "嗯")
    }

    @Test("what was left off is on record, and is counted with the other marks")
    func recorded() throws {
        let heard = "今天很好,明天也是。"
        let result = try asked().run(heard)
        #expect(result.rendered == "今天很好，明天也是")
        #expect(result.original == heard)

        let removed = result.segments.filter(\.isRemoval)
        #expect(removed.map { $0.edit?.original } == ["。"])
        #expect(removed.map { $0.edit?.ruleID } == [Rule.finalFullStop])

        // A mark and not a word: it is counted, with the comma that was made full-width,
        // and not listed among what was decided about the sentence.
        let summary = ChangeSummary(result)
        #expect(summary.routine[.punctuation] == 2)
        #expect(summary.changes.isEmpty)
    }

    @Test("a second pass finds nothing more to take")
    func idempotent() throws {
        let pipeline = try asked()
        for heard in ["我覺得可以。", "今天很好。明天也是。", "然後。。。", "他說「好。」"] {
            let once = try pipeline.run(heard).rendered
            #expect(try pipeline.run(once).rendered == once, "\(heard)")
        }
    }

    @Test("a rule file of one's own can ask for it, and can refuse it whatever was asked")
    func ownFiles() throws {
        let folder = FileManager.default.temporaryDirectory
            .appendingPathComponent("sayingtype-own-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let file = folder.appendingPathComponent("mine.yaml")

        try "enable: [\(Rule.finalFullStop)]\n".write(to: file, atomically: true, encoding: .utf8)
        #expect(try pipeline(personal: folder).run("我覺得可以。").rendered == "我覺得可以")

        try "disable: [\(Rule.finalFullStop)]\n".write(to: file, atomically: true, encoding: .utf8)
        let refused = try pipeline(asking: [Rule.finalFullStop], personal: folder)
        #expect(try refused.run("我覺得可以。").rendered == "我覺得可以。")
    }

    @Test("everyday sentences lose their last full stop and nothing else")
    func nothingElseIsTouched() throws {
        let file = repositoryRoot.appendingPathComponent(
            "Tests/Fixtures/script/everyday-sentences.txt")
        let sentences = try String(contentsOf: file, encoding: .utf8)
            .split(whereSeparator: \.isNewline).filter { !$0.hasPrefix("#") }.map(String.init)
        #expect(sentences.count > 200)
        // The rule by itself, which is all that differs and is quick.
        let rule = try #require(
            try asked().ruleEngine.ruleSet.active.first { $0.id == Rule.finalFullStop })
        let alone = RuleEngine(ruleSet: RuleSet(rules: [rule]))
        var taken = 0
        for sentence in sentences {
            let written = try alone.apply(sentence).rendered
            if sentence.hasSuffix("。"), !sentence.hasSuffix("。。") {
                #expect(written == String(sentence.dropLast()), "\(sentence)")
                taken += 1
            } else {
                #expect(written == sentence, "\(sentence)")
            }
        }
        // Not a test of a file with no full stops in it.
        #expect(taken > 0 || sentences.allSatisfy { !$0.hasSuffix("。") })

        // And the first acceptance case, through everything: the same but for its end.
        let case1 = "我昨天讀奧德賽跟鼠疫，我覺得卡繆對荒謬的處理跟異鄉人有點不同。"
        let asHeard = try pipeline().run(case1).rendered
        #expect(asHeard.hasSuffix("。"))
        #expect(try asked().run(case1).rendered == String(asHeard.dropLast()))
    }
}
