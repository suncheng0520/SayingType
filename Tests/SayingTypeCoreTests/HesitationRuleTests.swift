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

/// A person's own rules folder, gone when the test is.
private final class OwnRules {
    let url: URL

    init(_ text: String) throws {
        url = FileManager.default.temporaryDirectory
            .appendingPathComponent("sayingtype-own-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        try text.write(
            to: url.appendingPathComponent("mine.yaml"), atomically: true, encoding: .utf8)
    }

    deinit { try? FileManager.default.removeItem(at: url) }
}

@Suite("A clause that is only a hesitation sound")
struct HesitationRuleTests {

    /// Loaded once: reading the shipped files for every sentence below took eight seconds.
    private static let withTheRule = Result { try pipeline(asking: [Rule.hesitationClause]) }

    private func asked() throws -> Pipeline { try Self.withTheRule.get() }

    @Test("is left as heard until somebody asks for the rule")
    func offUntilAskedFor() throws {
        let shipped = try pipeline()
        #expect(try shipped.run("嗯，我覺得可以，嗯，那是降噪嗎").rendered == "嗯，我覺得可以，嗯，那是降噪嗎")
        let rule = shipped.ruleEngine.ruleSet.rules.first { $0.id == Rule.hesitationClause }
        #expect(rule?.enabled == false)
        #expect(!shipped.ruleEngine.ruleSet.active.map(\.id).contains(Rule.hesitationClause))
    }

    @Test(
        "is dropped, with the mark that closed it",
        arguments: [
            // Before the sentence, which is where a hum was written most often.
            ("嗯，我覺得可以", "我覺得可以"),
            ("嗯嗯，對", "對"),
            ("嗯， 我覺得可以", "我覺得可以"),
            ("嗯，嗯，走吧", "走吧"),
            // In the middle.
            ("我覺得可以，嗯，那是降噪嗎", "我覺得可以，那是降噪嗎"),
            ("我覺得可以。嗯，那是降噪嗎", "我覺得可以。那是降噪嗎"),
            ("好，嗯，呃，走吧", "好，走吧"),
            ("真的！欸，等一下", "真的！等一下"),
            // Between a comma and a full stop the comma goes and the full stop stays.
            ("我覺得可以，嗯。那是降噪嗎", "我覺得可以。那是降噪嗎"),
            // At the end.
            ("好。哦。", "好。"),
            ("好，嗯。", "好。"),
            ("好，嗯", "好"),
            ("好。呃", "好。"),
            // As the engines write it: a half-width comma, and Simplified.
            ("嗯,我覺得可以", "我覺得可以"),
            ("诶，我觉得可以", "我覺得可以"),
            // What the rule costs, and why it is not on by default: this was meant.
            ("喔喔喔，我懂了", "我懂了"),
        ])
    func dropped(heard: String, written: String) throws {
        #expect(try asked().run(heard).rendered == written)
    }

    @Test(
        "is kept where it is the whole of what was said, part of a clause, or a question",
        arguments: [
            // Said alone it is an answer, and dropping it would type nothing.
            "嗯。", "嗯", "哦！", "嗯嗯。", "嗯，嗯。", "嗯。哦。",
            // Inside a clause it is a word of the sentence.
            "他說哦，原來如此", "這個嗯怎麼說", "好喔，那就這樣", "是喔。好", "喔對，我忘了",
            "嗯哼，好",
            // Nobody hesitates with a question mark or an exclamation.
            "你說什麼，嗯？", "嗯？你說什麼", "好，哦！",
        ])
    func kept(heard: String) throws {
        #expect(try asked().run(heard).rendered == heard)
    }

    @Test("what was dropped is on record, and the recognised text can still be had")
    func recorded() throws {
        let heard = "嗯，我覺得可以，嗯。那是降噪嗎"
        let result = try asked().run(heard)
        #expect(result.rendered == "我覺得可以。那是降噪嗎")
        let changes = result.segments.filter(\.isChange)
        #expect(changes.map(\.text) == ["", ""])
        #expect(changes.map { $0.edit?.original } == ["嗯，", "，嗯"])
        #expect(changes.map { $0.edit?.ruleID } == [Rule.hesitationClause, Rule.hesitationClause])
        #expect(result.original == heard)

        let summary = ChangeSummary(result)
        #expect(summary.changes.map(\.original) == ["嗯，", "，嗯"])
        #expect(summary.changes.map(\.written) == ["", ""])
        // It is a decision about what was said, so it is listed and not counted.
        #expect(summary.routine.isEmpty)
    }

    @Test("a second pass finds nothing more to drop")
    func idempotent() throws {
        let pipeline = try asked()
        for heard in ["嗯，我覺得可以，嗯。那是降噪嗎", "好，嗯，呃，走吧", "好。哦。", "嗯，嗯，走吧"] {
            let once = try pipeline.run(heard).rendered
            #expect(try pipeline.run(once).rendered == once, "\(heard)")
        }
    }

    @Test("a dictionary term with such a clause in it is not opened")
    func aTermIsNotOpened() throws {
        let shipped = try asked()
        let title = DictionaryEntry(
            canonical: "《然後，嗯，就這樣》", aliases: ["然後，嗯，就這樣"], category: "books")
        let pipeline = Pipeline(
            mode: .correct,
            resolver: DictionaryResolver(dictionary: TermDictionary(entries: [title])),
            ruleEngine: shipped.ruleEngine)
        #expect(
            try pipeline.run("我讀然後，嗯，就這樣，嗯，很好看").rendered == "我讀《然後，嗯，就這樣》，很好看")
    }

    @Test("a rule file of one's own can ask for it, and can refuse it whatever was asked")
    func ownFiles() throws {
        let asking = try OwnRules("enable: [\(Rule.hesitationClause)]\n")
        #expect(try pipeline(personal: asking.url).run("嗯，我覺得可以").rendered == "我覺得可以")

        let refusing = try OwnRules("disable: [\(Rule.hesitationClause)]\n")
        let refused = try pipeline(asking: [Rule.hesitationClause], personal: refusing.url)
        #expect(try refused.run("嗯，我覺得可以").rendered == "嗯，我覺得可以")
    }

    @Test("sentences with no such clause are the same with the rule and without")
    func nothingElseIsTouched() throws {
        let file = repositoryRoot.appendingPathComponent(
            "Tests/Fixtures/script/everyday-sentences.txt")
        let sentences = try String(contentsOf: file, encoding: .utf8)
            .split(whereSeparator: \.isNewline).filter { !$0.hasPrefix("#") }.map(String.init)
        #expect(sentences.count > 200)
        // The rule by itself, which is all that differs and is quick: the whole pipeline
        // over these twice took eight seconds.
        let rule = try #require(
            try asked().ruleEngine.ruleSet.active.first { $0.id == Rule.hesitationClause })
        let alone = RuleEngine(ruleSet: RuleSet(rules: [rule]))
        for sentence in sentences {
            #expect(try alone.apply(sentence).rendered == sentence, "\(sentence)")
        }

        // And the first acceptance case, through everything.
        let case1 = "我昨天讀奧德賽跟鼠疫，我覺得卡繆對荒謬的處理跟異鄉人有點不同。"
        #expect(try asked().run(case1).rendered == pipeline().run(case1).rendered)
    }
}

@Suite("A rule that waits to be asked for")
struct RulesToAskForTests {

    private let waiting = Rule(
        id: "test.waiting", match: RulePattern(literal: "甲"), replace: "乙", enabled: false)

    @Test("is switched on by name, and a name that is no rule's is ignored")
    func switchedOnByName() {
        let set = RuleSet(rules: [waiting])
        #expect(set.active.isEmpty)
        #expect(set.switchingOn(["test.waiting"]).active.map(\.id) == ["test.waiting"])
        #expect(set.switchingOn(["test.gone"]) == set)
        #expect(set.switchingOn([]) == set)
    }

    @Test("is switched on by a later file's enable list, and off wins where a file says both")
    func enableList() throws {
        let asking = try RuleLoader.load(
            yaml: "enable: [test.waiting]\n", from: URL(fileURLWithPath: "/asking.yaml"))
        #expect(asking.enable == ["test.waiting"])
        #expect(RuleSet(rules: [waiting]).merged(with: asking).active.map(\.id) == ["test.waiting"])

        let both = RuleSet(disable: ["test.waiting"], enable: ["test.waiting"])
        #expect(RuleSet(rules: [waiting]).merged(with: both).active.isEmpty)

        // And a file after that may switch it off again.
        let after = RuleSet(rules: [waiting]).merged(with: asking)
            .merged(with: RuleSet(disable: ["test.waiting"]))
        #expect(after.active.isEmpty)
    }

    @Test("a rule may say it applies nowhere when the whole text is of one kind")
    func unlessWholeText() throws {
        let rule = Rule(
            id: "test.drop", match: RulePattern(regex: "啊"), replace: "",
            when: RuleConditions(unlessWholeText: "[啊！]*"))
        let engine = RuleEngine(ruleSet: RuleSet(rules: [rule]))
        #expect(try engine.apply("好啊走吧").rendered == "好走吧")
        #expect(try engine.apply("啊！").rendered == "啊！")
        #expect(try engine.apply("啊啊啊").rendered == "啊啊啊")
        // The whole text, not some of it: 啊！ is in here, and so is something else.
        #expect(try engine.apply("啊！好").rendered == "！好")
    }

    @Test("the condition is read from a file, and one that cannot be read stops the file")
    func fromAFile() throws {
        let yaml = """
            rules:
              - id: test.drop
                match: { regex: "啊" }
                replace: ""
                when:
                  unlessWholeText: "[啊！]*"
            """
        let set = try RuleLoader.load(yaml: yaml, from: URL(fileURLWithPath: "/drop.yaml"))
        #expect(set.rules.first?.when?.unlessWholeText == "[啊！]*")

        let broken = Rule(
            id: "test.broken", match: RulePattern(literal: "啊"), replace: "",
            when: RuleConditions(unlessWholeText: "[啊"))
        #expect(RuleLoader.fault(in: broken)?.contains("unlessWholeText") == true)
        #expect(throws: (any Error).self) {
            try RuleLoader.load(
                yaml: yaml.replacingOccurrences(of: "[啊！]*", with: "[啊"),
                from: URL(fileURLWithPath: "/broken.yaml"))
        }
    }
}
