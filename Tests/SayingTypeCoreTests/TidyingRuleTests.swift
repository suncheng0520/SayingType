import Foundation
import Testing

@testable import SayingTypeCore

private let shippedRules = repositoryRoot.appendingPathComponent("rules")
private let shippedDictionary = repositoryRoot.appendingPathComponent("dictionary")

private func pipeline(asking rules: [String]) throws -> Pipeline {
    try Pipeline.load(
        mode: .correct, profile: "writing", dictionaries: ["global", "books", "people", "ai"],
        dictionaryDirectory: shippedDictionary, ruleDirectory: shippedRules,
        enabledRules: rules)
}

private func everydaySentences() throws -> [String] {
    let file = repositoryRoot.appendingPathComponent("Tests/Fixtures/script/everyday-sentences.txt")
    return try String(contentsOf: file, encoding: .utf8)
        .split(whereSeparator: \.isNewline).filter { !$0.hasPrefix("#") }.map(String.init)
}

@Suite("A hesitation sound inside a clause")
struct HesitationInsideRuleTests {

    // Loaded once: reading the shipped files for every sentence below takes seconds.
    private static let alone = Result { try pipeline(asking: [Rule.hesitationInside]) }
    private static let both = Result {
        try pipeline(asking: [Rule.hesitationClause, Rule.hesitationInside])
    }

    @Test("is left as heard until somebody asks for the rule")
    func offUntilAskedFor() throws {
        let shipped = try pipeline(asking: [])
        #expect(try shipped.run("我想做一個呃學英文的東西").rendered == "我想做一個呃學英文的東西")
        let rule = shipped.ruleEngine.ruleSet.rules.first { $0.id == Rule.hesitationInside }
        #expect(rule?.enabled == false)
    }

    @Test(
        "is dropped, and nothing beside it",
        arguments: [
            // As both of Qwen3-ASR's models wrote them from a voice that did not stop.
            ("我想做一個呃學英文的東西", "我想做一個學英文的東西"),
            ("這個東西放在嗯桌子上面", "這個東西放在桌子上面"),
            ("在嗯呃那個畫面裡", "在那個畫面裡"),
            ("我呃，忘記了", "我，忘記了"),
            ("就是嗯，再想一下", "就是，再想一下"),
            ("我想想，嗯我覺得可以", "我想想，我覺得可以"),
            ("嗯我覺得可以", "我覺得可以"),
            ("呃呃我忘了", "我忘了"),
            ("他說呃這個不行", "他說這個不行"),
            ("好，嗯對，就這樣", "好，對，就這樣"),
            ("做一個呃 app", "做一個 app"),
        ])
    func dropped(heard: String, written: String) throws {
        #expect(try Self.alone.get().run(heard).rendered == written)
        #expect(try Self.both.get().run(heard).rendered == written)
    }

    @Test(
        "is kept where it is a word: said, answered, written, or part of another",
        arguments: [
            "他嗯了一聲", "他嗯一聲就走了", "他呃了一下", "他只說嗯，沒有別的", "他只回個嗯",
            "你回一個嗯就好", "我寫一個「嗯」給他", "嗯哼，好", "嗯嗯啊啊地說",
            "打呃打個不停", "呃逆就是打嗝",
            // Speaking of the sounds themselves.
            "像是嗯哦呃這樣的詞",
            // Nobody hesitates with a question mark or an exclamation.
            "你說什麼嗯？", "嗯？你說什麼",
            // These close a sentence or open one, and mean something.
            "是喔，好喔", "喔對，我忘了", "欸你看",
            // The whole of what was said is an answer.
            "嗯。", "嗯", "呃", "嗯，嗯。",
        ])
    func kept(heard: String) throws {
        #expect(try Self.alone.get().run(heard).rendered == heard)
    }

    @Test("a clause that is only a sound is the other rule's, and no mark is left alone")
    func aWholeClauseIsTheOtherRules() throws {
        for heard in ["嗯，我覺得可以", "我覺得可以，呃，那就這樣", "好，嗯。"] {
            #expect(try Self.alone.get().run(heard).rendered == heard)
        }
        #expect(try Self.both.get().run("嗯，我覺得呃可以，嗯，走吧").rendered == "我覺得可以，走吧")
    }

    @Test("what was dropped is on record")
    func recorded() throws {
        let result = try Self.alone.get().run("我想做一個呃學英文的東西")
        let changes = result.segments.filter(\.isChange)
        #expect(changes.map(\.text) == [""])
        #expect(changes.map { $0.edit?.original } == ["呃"])
        #expect(changes.map { $0.edit?.ruleID } == [Rule.hesitationInside])
        #expect(result.original == "我想做一個呃學英文的東西")
        #expect(ChangeSummary(result).changes.map(\.original) == ["呃"])
    }
}

@Suite("A word said twice while thinking")
struct RepeatedWordRuleTests {

    private static let alone = Result { try pipeline(asking: [Rule.repeatedWord]) }
    private static let all = Result { try pipeline(asking: Rule.fillers) }

    private static let said: [(String, String)] = [
        // Conjunctions and 就是, with the comma an engine writes at the pause and without.
        ("就是就是就是，我在想事情", "就是，我在想事情"),
        ("他的意思就是，就是不想去", "他的意思就是不想去"),
        ("就是就是說不一定", "就是說不一定"),
        ("然後，然後我們就去吃飯了", "然後我們就去吃飯了"),
        ("因為因為下雨了，所以所以我沒有去", "因為下雨了，所以我沒有去"),
        ("如果，如果可以的話", "如果可以的話"),
        ("比如說，比如說這個", "比如說這個"),
        // Words that can end a longer one, where they do not.
        ("應該，應該可以吧", "應該可以吧"),
        ("他應該，應該會來", "他應該會來"),
        ("我可能可能晚一點", "我可能晚一點"),
        ("還有，還有一件事", "還有一件事"),
        // Begun twice.
        ("我覺得，我覺得可以", "我覺得可以"),
        ("有沒有，有沒有別的顏色", "有沒有別的顏色"),
        ("你要不要要不要一起去", "你要不要一起去"),
        // This and that.
        ("這個這個東西放在桌上", "這個東西放在桌上"),
        ("那個那個文件，你寄給我了嗎？", "那個文件，你寄給我了嗎？"),
        ("這個，這個東西放在桌上", "這個東西放在桌上"),
        ("那個、那個，如果可以的話", "那個，如果可以的話"),
        // Who, where the clause begins.
        ("我我我不知道能不能改", "我不知道能不能改"),
        ("我，我不知道", "我不知道"),
        ("好啊，我我不知道", "好啊，我不知道"),
        ("我們，我們明天再說", "我們明天再說"),
        ("他他們明天來", "他們明天來"),
        ("然後我我就走了", "然後我就走了"),
        ("這這是什麼", "這是什麼"),
        // Little words.
        ("這是我的的想法", "這是我的想法"),
        ("我就就不去了", "我就不去了"),
        ("他是是我同學", "他是我同學"),
        ("這個是是我的", "這個是我的"),
        ("那些是是我的", "那些是我的"),
        // A verb said once too often before 看, which wants it twice.
        ("我想試試試看", "我想試試看"),
        ("試試試看能不能用", "試試看能不能用"),
        ("那就試試試試看吧", "那就試試看吧"),
        ("我應該會試試試看", "我應該會試試看"),
        ("你猜猜猜看", "你猜猜看"),
        ("我再找找找看", "我再找找看"),
        ("先用用用看再說", "先用用看再說"),
        ("好，聽聽聽看", "好，聽聽看"),
    ]

    @Test("is written once", arguments: said)
    func once(heard: String, written: String) throws {
        #expect(try Self.alone.get().run(heard).rendered == written)
        #expect(try Self.all.get().run(heard).rendered == written)
    }

    private static let meant = [
        // One ends what comes before and the other begins what follows. Both engines
        // wrote the comma; without it the words are the same.
        "問他，他也不知道", "問他他也不知道", "他告訴我們，我們可以走了",
        "他告訴我們我們可以走了", "還給我我的鑰匙", "你先給我，我再給他", "然後他，他也去了",
        // Written once, these would say the opposite, or nothing.
        "不應該，應該先問", "不可能，可能是他", "有可能，可能會下雨", "名副其實，其實他很努力",
        "不可能可能是別人", "最大的可能，可能就是他不來", "我說他是，是你不信",
        "你問他要不要，要不要都可以",
        // Two things, or three.
        "我要這個，這個比較好", "我要這個，這個，還有這個", "我要這個這個還有這個",
        "我要這個這個這個還有那個",
        "那個，那個，還有那個，都要", "你，你，還有你", "我，我和他都去",
        // Said twice because it was meant twice.
        "一二三，一二三，開始", "可以可以，沒問題", "可以，可以，沒問題", "好好好，我知道",
        "對對對", "是是是，你說得對", "不是不是，我是說這個", "沒有沒有", "真的真的很好吃",
        "真的，真的很好吃", "非常非常多", "很多很多人", "現在，現在就去", "我我我！",
        "謝謝謝謝", "加油加油", "哈哈哈哈", "有沒有？有沒有別的顏色？",
        // How Chinese says a little, each, or something or other.
        "看看就好", "試試看", "慢慢來", "討論討論再說", "一個一個來", "一步一步走",
        "叫什麼什麼的", "我想我想要一杯咖啡",
        // A word that ends in the verb, and then the verb twice.
        "我想嘗試試試看", "下次考試試試看新的方法", "你去面試試試看", "先測試試試看", "再重試試試看",
        "這首歌很好聽聽聽看", "我打算算算看", "就算算算看也好", "這個很好用用用看", "這個能用用用看",
        "我去訪問問問看",
        // 我想, and then 想想看; 你說, and then 說說看.
        "我想想想看", "你說說說看",
        // Twice is how it is said, three times with no 看 is somebody at a microphone, and
        // across a mark nothing is joined.
        "猜猜看", "找找看", "試試試", "你試試，試試看就知道",
        // Two words that happen to meet.
        "他現在在家", "的的確確是這樣", "這是我的，的確是我的", "達成目的的方法", "如果是我的的話",
        "那是是非題", "這個是是非題", "可是是真的", "這份成就就是他的", "不過不過如此而已", "投資標的的價格",
        "坐他的的士", "他就就業了", "那就，就業的問題呢",
    ]

    @Test("is left alone where it was meant, or where two words meet", arguments: meant)
    func kept(heard: String) throws {
        #expect(try Self.alone.get().run(heard).rendered == heard)
        #expect(try Self.all.get().run(heard).rendered == heard)
    }

    @Test(
        "a word that ends in 試 keeps it when 試試看 follows",
        arguments: [
            "嘗試", "嚐試", "考試", "面試", "測試", "口試", "筆試", "應試", "調試", "比試",
            "初試", "複試", "重試", "免試", "甄試", "路試",
        ])
    func wordsEndingInTheVerb(word: String) throws {
        for heard in ["我想\(word)試試看", "\(word)試試試看"] {
            #expect(try Self.alone.get().run(heard).rendered == heard)
        }
    }

    @Test(
        "every verb on the list, only before 看, and only where no word can end in it",
        arguments: ["聽", "問", "找", "做", "算", "猜", "用", "玩", "吃", "喝", "穿", "寫"])
    func everyVerb(verb: String) throws {
        let rule = try Self.alone.get()
        let thrice = String(repeating: verb, count: 3)
        let twice = String(repeating: verb, count: 2)
        for before in ["", "好，", "我", "你們", "我去", "再", "先"] {
            #expect(try rule.run("\(before)\(thrice)看").rendered == "\(before)\(twice)看")
            #expect(try rule.run("\(before)\(thrice)").rendered == "\(before)\(thrice)")
        }
        for before in ["很好", "這個能", "可以", "他會", "就", "不"] {
            #expect(try rule.run("\(before)\(thrice)看").rendered == "\(before)\(thrice)看")
        }
    }

    @Test("the four are asked for together, and each waits to be asked for")
    func together() throws {
        #expect(
            Rule.fillers == [
                Rule.hesitationClause, Rule.hesitationInside, Rule.repeatedCharacter,
                Rule.repeatedWord,
            ])
        let shipped = try pipeline(asking: []).ruleEngine.ruleSet
        #expect(shipped.rules.map(\.id).filter { $0.hasPrefix("fillers.") } == Rule.fillers)
        #expect(shipped.active.allSatisfy { !Rule.fillers.contains($0.id) })
        // What the settings give as their example.
        #expect(try pipeline(asking: Rule.fillers).run("嗯，就是就是這樣").rendered == "就是這樣")
    }

    @Test("a sound between the two goes first")
    func withAHesitationBetween() throws {
        let all = try Self.all.get()
        #expect(try all.run("就是，嗯，就是那樣").rendered == "就是那樣")
        #expect(try all.run("我呃我不知道").rendered == "我不知道")
        #expect(try all.run("放在這個嗯這個架子上").rendered == "放在這個架子上")
        #expect(try all.run("嗯，我們，我們明天，呃，明天再說").rendered == "我們明天，明天再說")
    }

    @Test("what was left out is on record, and the recognised text can still be had")
    func recorded() throws {
        let heard = "然後，然後我們就去吃飯了"
        let result = try Self.alone.get().run(heard)
        let changes = result.segments.filter(\.isChange)
        #expect(changes.map(\.text) == [""])
        #expect(changes.map { $0.edit?.original } == ["，然後"])
        #expect(changes.map { $0.edit?.ruleID } == [Rule.repeatedWord])
        #expect(result.original == heard)
        #expect(ChangeSummary(result).changes.map(\.original) == ["，然後"])
    }

    @Test("a second pass finds nothing more")
    func idempotent() throws {
        let all = try Self.all.get()
        for heard in Self.said.map(\.0) + Self.meant {
            let once = try all.run(heard).rendered
            #expect(try all.run(once).rendered == once, "\(heard)")
        }
    }

    @Test("a dictionary term is not opened")
    func aTermIsNotOpened() throws {
        let shipped = try Self.alone.get()
        let title = DictionaryEntry(
            canonical: "《然後然後》", aliases: ["然後然後"], category: "books")
        let pipeline = Pipeline(
            mode: .correct,
            resolver: DictionaryResolver(dictionary: TermDictionary(entries: [title])),
            ruleEngine: shipped.ruleEngine)
        #expect(try pipeline.run("我在讀然後然後，因為因為好看").rendered == "我在讀《然後然後》，因為好看")
    }

    @Test("ordinary sentences are the same with the rules and without")
    func nothingElseIsTouched() throws {
        let sentences = try everydaySentences()
        #expect(sentences.count > 200)
        // The rules by themselves, which is all that differs and is quick.
        let rules = try Self.all.get().ruleEngine.ruleSet.active
            .filter { Rule.fillers.contains($0.id) }
        #expect(rules.count == 4)
        let alone = RuleEngine(ruleSet: RuleSet(rules: rules))
        for sentence in sentences {
            #expect(try alone.apply(sentence).rendered == sentence, "\(sentence)")
        }
    }
}
