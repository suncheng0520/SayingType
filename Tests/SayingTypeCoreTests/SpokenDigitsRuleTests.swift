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

/// An engine that writes what it hears writes a code read out digit by digit as ten
/// Chinese numerals. The rule that writes such a run as figures waits to be asked for,
/// and these hold what it takes for digits said one by one and all that it does not.
@Suite("Digits said one by one")
struct SpokenDigitsRuleTests {

    private static let withTheRule = Result { try pipeline(asking: [Rule.spokenDigits]) }

    private func asked() throws -> Pipeline { try Self.withTheRule.get() }

    @Test("are written as heard until somebody asks for the rule")
    func offUntilAskedFor() throws {
        let shipped = try pipeline()
        #expect(try shipped.run("錯誤碼是二零零三三二九三九六").rendered == "錯誤碼是二零零三三二九三九六")
        let rule = shipped.ruleEngine.ruleSet.rules.first { $0.id == Rule.spokenDigits }
        #expect(rule?.enabled == false)
        #expect(!shipped.ruleEngine.ruleSet.active.map(\.id).contains(Rule.spokenDigits))
    }

    @Test(
        "four or more are written as figures",
        arguments: [
            ("錯誤碼是二零零三三二九三九六", "錯誤碼是2003329396"),
            ("二零二六年", "2026年"),
            ("零九一二三四五六七八", "0912345678"),
            ("驗證碼是四七一九。", "驗證碼是4719。"),
            // 〇 is nought too.
            ("二〇二六年", "2026年"),
            // As an engine writes it, Simplified around the run.
            ("错误码是二零零三", "錯誤碼是2003"),
            // Each run is judged by itself.
            ("從一九九九年到二零二六年", "從1999年到2026年"),
            // And only the run: a quantity beside it is as it was heard.
            ("二零二六年十二月二十五日", "2026年十二月二十五日"),
            // Counting aloud is a run like any other.
            ("密碼是一二三四", "密碼是1234"),
        ])
    func written(heard: String, written: String) throws {
        #expect(try asked().run(heard).rendered == written)
    }

    @Test(
        "fewer than four are left as heard",
        arguments: [
            "有一點", "一個", "一零一", "九二一", "二二八", "一二三木頭人",
            "房間號碼是一零一。", "他三三兩兩地走過來",
        ])
    func short(heard: String) throws {
        #expect(try asked().run(heard).rendered == heard)
    }

    @Test(
        "a stretch with 十百千萬 or 兩 in it is a quantity or a saying, and is left whole",
        arguments: [
            "二十三", "三百五十", "一五一十", "三三兩兩", "九九八十一",
            "一千二百三十四", "兩千零二十六年", "一萬兩千三百四十五",
            // The run touches one: counting to ten is not nine digits and a ten.
            "一二三四五六七八九十", "三萬一二三四",
        ])
    func quantities(heard: String) throws {
        #expect(try asked().run(heard).rendered == heard)
    }

    @Test(
        "a run across 點 from a number is part of that number",
        arguments: [
            "圓周率是三點一四一五九", "零點零零零一", "誤差是3點一四一五", "一二三四點五",
            "一二三四點五六七八",
        ])
    func besideAPoint(heard: String) throws {
        #expect(try asked().run(heard).rendered == heard)
    }

    @Test(
        "a run that touches a figure already written is left, or it would run on from it",
        arguments: [
            // Before it and after it, half-width and full-width.
            "A1二零二六", "二零二六1號", "Ａ１二零二六", "二零二六１號",
        ])
    func besideAWrittenFigure(heard: String) throws {
        // The rule by itself: the spacing rules have their own say about what is beside
        // a letter, and this is about the numerals.
        let rule = try #require(
            try asked().ruleEngine.ruleSet.active.first { $0.id == Rule.spokenDigits })
        let alone = RuleEngine(ruleSet: RuleSet(rules: [rule]))
        #expect(try alone.apply(heard).rendered == heard)
        // A letter beside it is no figure, and the run is written.
        #expect(try alone.apply("A二零二六B").rendered == "A2026B")
    }

    @Test("and 點 with no number across it is a word like any other")
    func afterAPointThatIsAWord() throws {
        #expect(try asked().run("重點二零二六年要完成").rendered == "重點2026年要完成")
        #expect(try asked().run("二零二六點子王").rendered == "2026點子王")
    }

    @Test("a dictionary term is never opened, and a run that reaches into one is left whole")
    func dictionaryTerms() throws {
        let rule = try #require(
            try asked().ruleEngine.ruleSet.active.first { $0.id == Rule.spokenDigits })
        let alone = RuleEngine(ruleSet: RuleSet(rules: [rule]))

        var text = AnnotatedText(raw: "我住在一二三四大樓，電話是五六七八九")
        try text.replace(3..<9, with: "一二三四大樓", edit: Edit(layer: .dictionary, category: "places"))
        #expect(try alone.apply(text).rendered == "我住在一二三四大樓，電話是56789")

        // The term is three of the seven. The stretch is not divided to get at the rest.
        var beside = AnnotatedText(raw: "一零一二三四五")
        try beside.replace(0..<3, with: "一零一", edit: Edit(layer: .dictionary, category: "places"))
        #expect(try alone.apply(beside).rendered == "一零一二三四五")
    }

    @Test("the marks are settled first, and the spacing rules see the figures")
    func amongTheOtherRules() throws {
        // A comma between two runs is between Chinese characters when it is looked at.
        #expect(try asked().run("一九九九,二零二六.").rendered == "1999，2026。")
        // No space beside a bare number, which is how a number an engine wrote is left.
        #expect(try asked().run("錯誤碼是二零零三").rendered == "錯誤碼是2003")
        #expect(try pipeline().run("錯誤碼是2003").rendered == "錯誤碼是2003")
        // With a letter it is a word, and is set off as the same word is when an engine
        // writes the figures itself.
        #expect(try asked().run("型號是一二三四A").rendered == "型號是 1234A")
        #expect(try pipeline().run("型號是1234A").rendered == "型號是 1234A")
        #expect(try asked().run("版本A一二三四號").rendered == "版本 A1234 號")
        #expect(try pipeline().run("版本A1234號").rendered == "版本 A1234 號")
    }

    @Test("what was heard is on record, and the change is listed and not counted")
    func recorded() throws {
        let heard = "錯誤碼是二零零三三二九三九六"
        let result = try asked().run(heard)
        #expect(result.original == heard)

        let edits = result.segments.compactMap(\.edit).filter { $0.ruleID == Rule.spokenDigits }
        #expect(edits.map(\.original) == ["二零零三三二九三九六"])
        #expect(edits.map(\.layer) == [.rule])

        // It changed how something a person said is written, so it is shown to them.
        let summary = ChangeSummary(result)
        #expect(
            summary.changes.map { [$0.original, $0.written] } == [["二零零三三二九三九六", "2003329396"]])
        #expect(summary.changes.first?.source == Rule.spokenDigits)
        #expect(summary.routine.isEmpty)
    }

    @Test("a second pass finds nothing more to write")
    func idempotent() throws {
        let pipeline = try asked()
        for heard in [
            "錯誤碼是二零零三三二九三九六", "二零二六年十二月二十五日", "一二三四點五六七八",
            "型號是一二三四A", "三萬一二三四", "2零二六九",
        ] {
            let once = try pipeline.run(heard).rendered
            #expect(try pipeline.run(once).rendered == once, "\(heard)")
        }
    }

    /// The spacing rules run after this one and put a space between a word with a letter
    /// in it and a Chinese character. So what stood beside a run on the first pass may
    /// stand a space away on the second, and a guard that looked only at the character
    /// beside the run let the second pass write what the first had left.
    @Test(
        "a second pass changes nothing where the spacing rules moved what stood beside a run",
        arguments: [
            "A1二零二六", "二零二六1A", "A3點一四一五", "一二三四點5A", "A1 二零二六", "二零二六 1A",
        ])
    func idempotentBesideAWord(heard: String) throws {
        let pipeline = try asked()
        let once = try pipeline.run(heard).rendered
        #expect(try pipeline.run(once).rendered == once, "\(heard) -> \(once)")
    }

    @Test("a second pass changes nothing, over strings made of what the rule looks at")
    func idempotentOverManyStrings() throws {
        // Runs long enough and too short, and every kind of character the rule's pattern
        // tells apart or the rules after it move things about by. Pieces and not single
        // characters, or four digits in a row would hardly ever come up.
        let pieces = [
            "二零二六", "一二三四五", "〇九一二", "零九", "一", "十", "兩", "點", "1", "7", "３", "A", "b",
            " ", "，", ",", "是", "。",
        ]
        let rules = try #require(try asked().ruleEngine.ruleSet.active as [Rule]?)
        let engine = RuleEngine(ruleSet: RuleSet(rules: rules))
        // A generator with a fixed start, so a failure is the same failure every run.
        var state: UInt64 = 0x5EED_D161_7500_0001
        func next(_ bound: Int) -> Int {
            state = state &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
            return Int((state >> 33) % UInt64(bound))
        }
        var failures: [String] = []
        for _ in 0..<4_000 {
            let heard = (0..<(2 + next(6))).map { _ in pieces[next(pieces.count)] }.joined()
            let once = try engine.apply(heard).rendered
            let twice = try engine.apply(once).rendered
            if once != twice, failures.count < 8 {
                failures.append("\(heard) -> \(once) -> \(twice)")
            }
        }
        #expect(failures.isEmpty, "\(failures)")
    }

    @Test("with the other rules that wait to be asked for")
    func withTheOthers() throws {
        let all = try pipeline(
            asking: [Rule.hesitationClause, Rule.finalFullStop, Rule.spokenDigits])
        #expect(try all.run("嗯，錯誤碼是二零零三。").rendered == "錯誤碼是2003")
    }

    @Test("a rule file of one's own can ask for it, and can refuse it whatever was asked")
    func ownFiles() throws {
        let folder = FileManager.default.temporaryDirectory
            .appendingPathComponent("sayingtype-own-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let file = folder.appendingPathComponent("mine.yaml")

        try "enable: [\(Rule.spokenDigits)]\n".write(to: file, atomically: true, encoding: .utf8)
        #expect(try pipeline(personal: folder).run("二零二六年").rendered == "2026年")

        try "disable: [\(Rule.spokenDigits)]\n".write(to: file, atomically: true, encoding: .utf8)
        let refused = try pipeline(asking: [Rule.spokenDigits], personal: folder)
        #expect(try refused.run("二零二六年").rendered == "二零二六年")
    }

    @Test("everyday sentences have no such run in them, and none is changed")
    func everydaySentences() throws {
        let file = repositoryRoot.appendingPathComponent(
            "Tests/Fixtures/script/everyday-sentences.txt")
        let sentences = try String(contentsOf: file, encoding: .utf8)
            .split(whereSeparator: \.isNewline).filter { !$0.hasPrefix("#") }.map(String.init)
        #expect(sentences.count > 200)
        let rule = try #require(
            try asked().ruleEngine.ruleSet.active.first { $0.id == Rule.spokenDigits })
        let alone = RuleEngine(ruleSet: RuleSet(rules: [rule]))
        for sentence in sentences {
            #expect(try alone.apply(sentence).rendered == sentence, "\(sentence)")
        }

        // And the first acceptance case, through everything, is as it was.
        let case1 = "我昨天讀奧德賽跟鼠疫，我覺得卡繆對荒謬的處理跟異鄉人有點不同。"
        #expect(try asked().run(case1).rendered == (try pipeline().run(case1).rendered))
    }
}

/// The rule above cannot be written with a pattern and one replacement: each character
/// of what it finds has a figure of its own. `translate` is that, for any rule file.
@Suite("A rule that writes each character its own way")
struct TranslateRuleTests {

    private func rule(
        literal: String? = nil, regex: String? = nil, replace: String = "",
        translate: [String: String]?
    ) -> Rule {
        Rule(
            id: "test.translate", match: RulePattern(literal: literal, regex: regex),
            replace: replace, translate: translate)
    }

    private let wide = ["１": "1", "２": "2", "３": "3"]

    @Test("each character that has an entry is written as its entry, and the rest stay")
    func eachCharacter() throws {
        let engine = RuleEngine(
            ruleSet: RuleSet(rules: [rule(regex: "第[１２３]+號", translate: wide)]))
        let result = try engine.apply("我是第１２３號，不是１２３")
        #expect(result.rendered == "我是第123號，不是１２３")
        // 第 and 號 were matched and not changed, so they are not this rule's work.
        #expect(result.segments.compactMap(\.edit).map(\.original) == ["１２３"])
    }

    @Test("it works with a literal too")
    func literal() throws {
        let engine = RuleEngine(ruleSet: RuleSet(rules: [rule(literal: "１２", translate: wide)]))
        #expect(try engine.apply("１２３１２").rendered == "12３12")
    }

    @Test("a match with nothing in the table is no edit")
    func nothingToWrite() throws {
        let engine = RuleEngine(ruleSet: RuleSet(rules: [rule(regex: "[０-９]+", translate: wide)]))
        let result = try engine.apply("４５６")
        #expect(result.rendered == "４５６")
        #expect(result.segments.compactMap(\.edit).isEmpty)
    }

    @Test("it may not write into a dictionary term")
    func dictionaryTerm() throws {
        var text = AnnotatedText(raw: "１２３和１２３")
        try text.replace(0..<3, with: "１２３", edit: Edit(layer: .dictionary, category: "things"))
        let engine = RuleEngine(ruleSet: RuleSet(rules: [rule(regex: "[１２３]+", translate: wide)]))
        #expect(try engine.apply(text).rendered == "１２３和123")
    }

    @Test("a rule file says it in place of replace")
    func fromAFile() throws {
        let yaml = """
            rules:
              - id: personal.wide-figures
                description: full-width figures are written half-width
                match: { regex: "[０-９]+" }
                translate: { "１": "1", "２": "2", ３: "3" }
            """
        let set = try RuleLoader.load(yaml: yaml, from: URL(fileURLWithPath: "/tmp/mine.yaml"))
        #expect(set.rules.first?.translate == wide)
        #expect(set.rules.first?.replace == "")
        #expect(try RuleEngine(ruleSet: set).apply("１２３").rendered == "123")
    }

    @Test("as a person's own rule it runs after the shipped ones")
    func asAPersonalRule() throws {
        let folder = FileManager.default.temporaryDirectory
            .appendingPathComponent("sayingtype-own-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let yaml = """
            rules:
              - id: personal.wide-figures
                match: { regex: "[０-９]+" }
                translate: { "１": "1", "２": "2", "３": "3" }
            """
        try yaml.write(
            to: folder.appendingPathComponent("mine.yaml"), atomically: true, encoding: .utf8)
        #expect(try pipeline(personal: folder).run("我是第１２３號").rendered == "我是第123號")
    }

    @Test(
        "what is wrong with one is found when it is loaded",
        arguments: [
            // Two answers to what the match becomes.
            ("replace: \"x\"\n    translate: { \"１\": \"1\" }", "both"),
            // A key that is not one character is never met in a text read character by
            // character, and the rule would do nothing without a word.
            ("translate: { \"１２\": \"12\" }", "one character"),
            ("translate: { \"\": \"1\" }", "one character"),
            ("translate: {}", "empty"),
        ])
    func faults(body: String, mentions: String) {
        let yaml = """
            rules:
              - id: personal.broken
                match: { regex: "[０-９]+" }
                \(body)
            """
        #expect {
            try RuleLoader.load(yaml: yaml, from: URL(fileURLWithPath: "/tmp/mine.yaml"))
        } throws: { error in
            "\(error)".contains("personal.broken") && "\(error)".contains(mentions)
        }
    }

    @Test("a rule with neither is not a rule")
    func neither() {
        let yaml = """
            rules:
              - id: personal.broken
                match: { regex: "[０-９]+" }
            """
        #expect(throws: (any Error).self) {
            try RuleLoader.load(yaml: yaml, from: URL(fileURLWithPath: "/tmp/mine.yaml"))
        }
    }

    @Test("a rule that deletes is still written with an empty replace")
    func emptyReplaceStillDeletes() throws {
        let yaml = """
            rules:
              - id: personal.drop
                match: { literal: "呃" }
                replace: ""
            """
        let set = try RuleLoader.load(yaml: yaml, from: URL(fileURLWithPath: "/tmp/mine.yaml"))
        #expect(set.rules.first?.translate == nil)
        #expect(try RuleEngine(ruleSet: set).apply("呃好").rendered == "好")
    }
}
