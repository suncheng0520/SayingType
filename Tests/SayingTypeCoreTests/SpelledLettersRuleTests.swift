import Foundation
import Testing

@testable import SayingTypeCore

private let shippedRules = repositoryRoot.appendingPathComponent("rules")
private let shippedDictionary = repositoryRoot.appendingPathComponent("dictionary")
private let spelledLetters = "spacing.spelled-letters"

private func pipeline(mode: Mode = .correct, profile: String = "writing") throws -> Pipeline {
    try Pipeline.load(
        mode: mode, profile: profile,
        dictionaries: ["global", "books", "people", "ai", "programming"],
        dictionaryDirectory: shippedDictionary, ruleDirectory: shippedRules)
}

@Suite("Letters read out one by one")
struct SpelledLettersRuleTests {

    // Loaded once: reading the shipped files for every sentence below takes seconds.
    private static let shipped = Result { try pipeline() }

    private static let acronyms: [(String, String)] = [
        // As Qwen3-ASR wrote them, in two voices.
        ("這個A P P很好用。", "這個 APP 很好用。"),
        ("請打開 A P I 的文件。", "請打開 API 的文件。"),
        ("L L M 的回答不一定對。", "LLM 的回答不一定對。"),
        ("請掃Q R code。", "請掃 QR code。"),
        ("請C C給我。", "請 CC 給我。"),
        ("這是B U G。", "這是 BUG。"),
        ("我考T O E F L和I E L T S。", "我考 TOEFL 和 IELTS。"),
        ("這個 A P P 的 U I 和 A P I 都要改。", "這個 APP 的 UI 和 API 都要改。"),
        ("唯一 A P I 的文件。", "唯一 API 的文件。"),
        ("車牌是A B C一二三四。", "車牌是 ABC 一二三四。"),
        // Beside a mark, another acronym, a word and a figure. A letter that is part of
        // what stands beside it is not one of the row.
        ("A P P，U I，還有「A P I」", "APP，UI，還有「API」"),
        ("用 MCP A P I 串起來", "用 MCP API 串起來"),
        ("把 A P I Key 放進去", "把 API Key 放進去"),
        ("買 Q C USB 線", "買 QC USB 線"),
        ("買 A I Intel 的電腦", "買 AI Intel 的電腦"),
        ("我們的 A I R&D 部門", "我們的 AI R&D 部門"),
        ("這塊板子有 U S B I/O", "這塊板子有 USB I/O"),
        ("這個 A P I C++ 也能用", "這個 API C++ 也能用"),
        ("這個 S D K C# 也能用", "這個 SDK C# 也能用"),
        ("The A P P I'm using", "The APP I'm using"),
        ("The A P P I’m using", "The APP I’m using"),
        ("放M P3來聽", "放 MP3 來聽"),
        // A unit after its number is a word too.
        ("三十二G B的記憶體", "三十二 GB 的記憶體"),
        ("三十二G B RAM 很夠用", "三十二 GB RAM 很夠用"),
        ("我有三 C D 要賣", "我有三 CD 要賣"),
        ("大概五 C M 長", "大概五 CM 長"),
        ("先照 C T X-ray 晚點再說", "先照 CT X-ray 晚點再說"),
        ("The A P P is free.", "The APP is free."),
        ("Open the A P I.", "Open the API."),
    ]

    @Test("are written together", arguments: acronyms)
    func joined(heard: String, written: String) throws {
        #expect(try Self.shipped.get().run(heard).rendered == written)
    }

    private static let partly: [(String, String)] = [
        ("三C A P P 排行榜。", "三 C APP 排行榜。"),
        ("三D V R眼鏡很重。", "三 D VR 眼鏡很重。"),
        ("四K H D R的電視", "四 K HDR 的電視"),
        ("3C A P P 排行榜", "3C APP 排行榜"),
        ("這條線支援 Type C P D 快充。", "這條線支援 Type C PD 快充。"),
        ("這條線支援 Type-C P D 快充。", "這條線支援 Type-C PD 快充。"),
        ("R&D A P P 的規格", "R&D APP 的規格"),
        ("I/O A P I 的文件", "I/O API 的文件"),
        ("B2B A P I 的文件", "B2B API 的文件"),
        ("一份 PhD C V", "一份 PhD CV"),
        ("U.S A P P 商店", "U.S APP 商店"),
    ]

    @Test("a letter that belongs to what is before it stays there", arguments: partly)
    func aLetterOfSomethingElse(heard: String, written: String) throws {
        #expect(try Self.shipped.get().run(heard).rendered == written)
    }

    @Test(
        "the letter of a number is the number's, however the engine spaced it",
        arguments: ["2", "5", "8", "二", "三", "四", "五", "六", "八"])
    func aLetterOfANumber(number: String) throws {
        let gap = number.allSatisfy(\.isASCII) ? "" : " "
        #expect(
            try Self.shipped.get().run("\(number)G A P P 的速度很快。").rendered
                == "\(number)\(gap)G APP 的速度很快。")
        #expect(
            try Self.shipped.get().run("\(number) G A P P 的速度很快。").rendered
                == "\(number) G APP 的速度很快。")
    }

    private static let asTheyAre = [
        // Two acronyms, LLM and API, with nothing to say where the first one ends.
        "用 L L M A P I 寫程式",
        // Two letters that are two things.
        "我會寫 C C 加加", "C C++ 都會", "C C# 都會", "選項有 A、B、C", "從 A 到 B", "Plan B 比較好",
        // I, said twice while looking for the next word, is not the number two.
        "I I can't do it.", "The A P I I use is free.", "He got an A I think.",
        "A I’m not sure", "A=B B=C",
        // How a name is written.
        "我在讀 T.S. Eliot 的詩", "J.K. 羅琳寫的書", "A I'm not sure",
        // Small letters are words as often as not.
        "i g 上面有照片", "a b c",
        "一個 A 一個 B", "AB 型", "X 光",
    ]

    @Test("are left alone where they are not one word", arguments: asTheyAre)
    func kept(heard: String) throws {
        #expect(try Self.shipped.get().run(heard).rendered == heard)
    }

    @Test("the same in every profile, and not at all where nothing is corrected")
    func everyProfile() throws {
        for profile in ["default", "writing", "coding", "chat"] {
            #expect(
                try pipeline(profile: profile).run("這個A P P很好用").rendered == "這個 APP 很好用",
                "\(profile)")
        }
        #expect(try pipeline(mode: .raw).run("這個A P P很好用").rendered == "這個A P P很好用")
    }

    @Test("a second pass finds nothing more")
    func idempotent() throws {
        let shipped = try Self.shipped.get()
        for heard in (Self.acronyms + Self.partly).map(\.0) + Self.asTheyAre + ["Swift U I 好寫"] {
            let once = try shipped.run(heard).rendered
            #expect(try shipped.run(once).rendered == once, "\(heard)")
        }
    }

    // MARK: - The dictionary

    @Test("the dictionary is asked about the word, and not about its letters")
    func theDictionaryReadsTheWord() throws {
        // The shipped dictionary lists `Swift UI`, and the engine wrote this.
        let result = try Self.shipped.get().run("Swift U I比較好寫")
        #expect(result.rendered == "SwiftUI 比較好寫")
        let changes = ChangeSummary(result).changes
        #expect(changes.map(\.original) == ["Swift U I"])
        #expect(changes.map(\.written) == ["SwiftUI"])
        #expect(changes.map(\.layer) == [.dictionary])
    }

    private static func run(_ heard: String, with entry: DictionaryEntry) throws -> String {
        try Pipeline(
            mode: .correct,
            resolver: DictionaryResolver(dictionary: TermDictionary(entries: [entry])),
            ruleEngine: shipped.get().ruleEngine
        ).run(heard).rendered
    }

    @Test("a term of one's own is found in the word, and written as it is listed")
    func aTermOfOnesOwn() throws {
        let app = DictionaryEntry(canonical: "App", category: "things")
        #expect(try Self.run("這個A P P很好用", with: app) == "這個 App 很好用")
    }

    @Test("letters the dictionary lists one by one are the dictionary's")
    func listedLetterByLetter() throws {
        // Somebody may have taught a word as the engine wrote it that day.
        let taught = DictionaryEntry(
            canonical: "小程式", aliases: ["A P P"], category: "things")
        #expect(try Self.run("這個A P P很好用", with: taught) == "這個小程式很好用")
        // Only as it is listed: joined, those letters are in the middle of this.
        #expect(try Self.run("I am happy", with: taught) == "I am happy")
        let inside = DictionaryEntry(
            canonical: "甲板", aliases: ["Deck U I"], category: "things")
        #expect(try Self.run("Deck U I好寫，這個 U I 不好", with: inside) == "甲板好寫，這個 UI 不好")
        // Or want them that way.
        let apart = DictionaryEntry(canonical: "S H E", category: "music")
        #expect(try Self.run("我在聽S H E的歌", with: apart) == "我在聽 S H E 的歌")
    }

    // MARK: - The record

    @Test("counted with the spaces and not listed, and the recognised text can still be had")
    func recorded() throws {
        let heard = "這個 A P P 和 U I 都要改"
        let result = try Self.shipped.get().run(heard)
        #expect(result.rendered == "這個 APP 和 UI 都要改")
        #expect(result.original == heard)
        let summary = ChangeSummary(result)
        #expect(summary.changes.isEmpty)
        #expect(summary.routine == [.spacing: 2])
    }

    @Test("a rule file of one's own can switch it off")
    func switchedOff() throws {
        let shipped = try Self.shipped.get()
        let own = Pipeline(
            mode: .correct, resolver: shipped.resolver,
            ruleEngine: RuleEngine(
                ruleSet: shipped.ruleEngine.ruleSet.merged(
                    with: RuleSet(disable: [spelledLetters]))))
        #expect(try own.run("這個 A P P 很好用").rendered == "這個 A P P 很好用")
    }

    // MARK: - Before the dictionary

    @Test("a rule runs before the dictionary when it says so, and once")
    func beforeTheDictionary() throws {
        let yaml = """
            rules:
              - id: early
                beforeDictionary: true
                match: { literal: "甲" }
                replace: "乙"
              - id: late
                match: { literal: "乙" }
                replace: "丙"
            """
        let rules = try RuleLoader.load(yaml: yaml, from: URL(fileURLWithPath: "/t.yaml"))
        #expect(rules.rules.map(\.beforeDictionary) == [true, false])
        let engine = RuleEngine(ruleSet: rules)
        #expect(try engine.prepare(AnnotatedText(raw: "甲乙")).rendered == "乙乙")
        #expect(try engine.apply("甲乙").rendered == "甲丙")
        #expect(try engine.explain(AnnotatedText(raw: "甲")).map(\.rule.id) == ["early", "late"])
        // The dictionary sees what the first left, and the second sees what the dictionary did.
        let pipeline = Pipeline(
            mode: .correct,
            resolver: DictionaryResolver(
                dictionary: TermDictionary(entries: [
                    DictionaryEntry(canonical: "丁", aliases: ["乙戊"], category: "things")
                ])),
            ruleEngine: engine)
        #expect(try pipeline.run("甲戊，甲").rendered == "丁，丙")
        #expect(try engine.verifyIdempotent(on: AnnotatedText(raw: "甲")))
    }

    @Test("what the dictionary finds as it was heard, such a rule leaves to it")
    func theDictionaryHasTheFirstWord() throws {
        let rule = Rule(
            id: "early", match: RulePattern(literal: "甲"), replace: "乙", beforeDictionary: true)
        let pipeline = Pipeline(
            mode: .correct,
            resolver: DictionaryResolver(
                dictionary: TermDictionary(entries: [
                    DictionaryEntry(canonical: "丁", aliases: ["甲戊"], category: "things")
                ])),
            ruleEngine: RuleEngine(ruleSet: RuleSet(rules: [rule])))
        #expect(try pipeline.run("甲戊，甲").rendered == "丁，乙")
    }

    @Test(
        "a rule before the dictionary may not ask about a dictionary term, which is not there yet",
        arguments: [
            "left: { category: books }", "right: { anyCategory: true }",
            "betweenSameCategorySpans: true",
        ])
    func nothingToAskAbout(condition: String) throws {
        let yaml = """
            rules:
              - id: early
                beforeDictionary: true
                match: { literal: "甲" }
                replace: "乙"
                when: { \(condition) }
            """
        let error = #expect(throws: RuleLoader.LoadError.self) {
            try RuleLoader.load(yaml: yaml, from: URL(fileURLWithPath: "/t.yaml"))
        }
        #expect(error?.detail.contains("before the dictionary") == true)
        // The same condition is fine in a rule that runs after it, and the other way round.
        for (this, that) in [
            ("beforeDictionary: true", "beforeDictionary: false"),
            (condition, "left: { script: han }"),
        ] {
            let fine = yaml.replacingOccurrences(of: this, with: that)
            #expect(throws: Never.self) {
                try RuleLoader.load(yaml: fine, from: URL(fileURLWithPath: "/t.yaml"))
            }
        }
    }
}
