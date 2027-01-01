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

@Suite("A character said twice while thinking")
struct RepeatedCharacterRuleTests {

    // Loaded once: reading the shipped files for every sentence below takes seconds.
    private static let alone = Result { try pipeline(asking: [Rule.repeatedCharacter]) }
    private static let all = Result { try pipeline(asking: Rule.fillers) }

    @Test("is left as heard until somebody asks for the rule")
    func offUntilAskedFor() throws {
        let shipped = try pipeline(asking: [])
        #expect(try shipped.run("我會還還要再試一次").rendered == "我會還還要再試一次")
        let rule = shipped.ruleEngine.ruleSet.rules.first { $0.id == Rule.repeatedCharacter }
        #expect(rule?.enabled == false)
    }

    private static let said: [(String, String)] = [
        // As Qwen3-ASR wrote them from a voice that said the character twice.
        ("我會還還要再試一次", "我會還要再試一次"),
        ("我還還沒吃飯", "我還沒吃飯"),
        ("還還是算了吧", "還是算了吧"),
        ("我還還是覺得不好", "我還是覺得不好"),
        ("我想去去看那部電影", "我想去看那部電影"),
        ("我去去洗手間，你等我一下就回來", "我去洗手間，你等我一下就回來"),
        ("他會會晚一點到", "他會晚一點到"),
        ("要要去哪裡", "要去哪裡"),
        ("手機要要換新的", "手機要換新的"),
        ("我要要要去上課", "我要去上課"),
        ("我能能夠自己來", "我能夠自己來"),
        ("我在在想晚餐吃什麼", "我在想晚餐吃什麼"),
        ("我在在學校等你", "我在學校等你"),
        ("我在在線上等你", "我在線上等你"),
        ("他有有一個問題", "他有一個問題"),
        ("我不不知道", "我不知道"),
        ("大家都都同意", "大家都同意"),
        ("我也也想去", "我也想去"),
        ("今天很很熱", "今天很熱"),
        ("我把把門關了", "我把門關了"),
        ("他早就就說過了", "他早就說過了"),
        ("他的成就就就在這裡", "他的成就就在這裡"),
        ("我再再說一次", "我再說一次"),
        ("他才才剛到", "他才剛到"),
        ("我被被老師罵", "我被老師罵"),
        ("我被被他們的狗追", "我被他們的狗追"),
        ("我給給他看了", "我給他看了"),
        ("我給給他們的孩子買書", "我給他們的孩子買書"),
        ("我跟跟他說你的事情", "我跟他說你的事情"),
        ("我跟跟他講你的事情", "我跟他講你的事情"),
        ("我跟跟他聊你的事情", "我跟他聊你的事情"),
        ("我跟跟他們的老師約好了", "我跟他們的老師約好了"),
        ("我從從昨天開始", "我從昨天開始"),
        ("我對對他的看法不一樣", "我對他的看法不一樣"),
        ("我對對他們的看法不一樣", "我對他們的看法不一樣"),
        ("我沒沒有帶", "我沒有帶"),
        ("你可可以幫我嗎", "你可以幫我嗎"),
        ("讓我自自己來", "讓我自己來"),
        ("那那你要怎麼辦", "那你要怎麼辦"),
        // The first half of a word, and then the word.
        ("因因為下雨了", "因為下雨了"),
        ("如如果明天下雨，就改期", "如果明天下雨，就改期"),
        ("或或者，你先去也可以", "或者，你先去也可以"),
        ("雖雖然很貴，但是很好用", "雖然很貴，但是很好用"),
        ("而而且，他還不知道", "而且，他還不知道"),
        ("其其實，我不太想去", "其實，我不太想去"),
        ("我應應該會晚一點到", "我應該會晚一點到"),
        ("他已已經出門了", "他已經出門了"),
        ("我現現在沒有空", "我現在沒有空"),
        ("你怎怎麼還在這裡", "你怎麼還在這裡"),
        ("你為為什麼不說", "你為什麼不說"),
        ("我只只是想問一下", "我只是想問一下"),
        // Three of these the engine set off with a comma however short the break was, and
        // alone they are nothing.
        ("然，然後我們就回家了", "然後我們就回家了"),
        ("所，所以我決定不去", "所以我決定不去"),
        ("好，但，但是他沒有回信", "好，但是他沒有回信"),
        // More than twice.
        ("我會還還還要再試", "我會還要再試"),
        ("我想去去去看", "我想去看"),
        ("他會會會晚到", "他會晚到"),
        // In the script the engine writes.
        ("他们会还还要再去几次。", "他們會還要再去幾次。"),
    ]

    @Test("is written once", arguments: said)
    func once(heard: String, written: String) throws {
        #expect(try Self.alone.get().run(heard).rendered == written)
        #expect(try Self.all.get().run(heard).rendered == written)
    }

    private static let meant = [
        // One ends a word and the next begins one.
        "演唱會會延期", "社會會變", "這個功能能關掉嗎", "他可能能來", "他現在在家", "東西存在在那裡",
        "棉被被偷了", "天才才做得到", "腳跟跟地面", "只有有去的人知道", "所有有一個孩子的人",
        "他的反應應該很快", "我發現現在沒人", "我認為為什麼不重要", "去修廁所所以晚到",
        "突然然後就停了", "不但但是", "原因因為人而異", "六都都是", "首都都塞車",
        "該還還沒還的錢", "你下去去拿東西", "我上去去叫他", "要不不知道要等多久",
        "水都供給給他們了", "把糧食配給給他們", "腳跟跟大拇指都痛", "我反對對他動手",
        "一再再問同樣的事", "一把把鑰匙掛在牆上",
        // A name can end in one.
        "小野達也也會來",
        // Said twice is how it is said.
        "看看就好", "我去去就來", "我去去洗手間就回來", "我去去就好", "我去去再說", "他去去來來好幾趟",
        "我會會他", "我去會會他們",
        "我就會會這個人", "我會會老朋友", "我幫你把把關", "你跟跟看", "讓讓他吧", "老神在在",
        "這在在顯示他沒說謊", "他再再強調", "他再再說明原因", "從從容容", "沒沒無聞", "一一說明",
        "老師一一點名", "對對對，就是這樣", "有有有，我有看到", "有有有看到啦", "要要要，我要",
        "要要要我想要", "很很很好吃", "去去去，走開",
        // Two words that are one character each.
        "我還還他錢", "我還還不起", "我還還不了", "他還還不出錢", "我還還不完", "這筆帳他還還不清",
        "他還還不上", "你還還是不還", "你還還是我還", "還還是不還，你說", "我還還一千塊",
        "我想去去過的店", "我想去去不了", "他要要錢", "我想要要是能去就好了", "只要要去的人都算",
        "那那個你要嗎", "那那天你在哪", "他有有時效的票", "我有有用的東西", "我有有把握的科目",
        // Said of somebody: 對 and then 對我好的人.
        "我對對我好的人很好", "我跟跟我告白的人說不行", "我給給我建議的人回信", "他被被他罵的人打",
        "我跟跟他說過話的人都熟", "他把把比他高的人都推開",
        // A drink, which is not 可以.
        "這可可以前很便宜", "這可可能喝嗎",
        // With a mark between, each may close its clause and open the next.
        "他會，會晚一點到", "還，還是不還", "我去，去年就去過了", "他就，就是不聽", "你要，要多少",
        "我還，還沒有決定",
    ]

    @Test("is left alone where it was meant, or where two words meet", arguments: meant)
    func kept(heard: String) throws {
        #expect(try Self.alone.get().run(heard).rendered == heard)
    }

    /// What stands before, which ends in the character, and words that begin with it.
    private static let beginnings: [(String, String)] = [
        (
            "他就",
            """
            就業 就醫 就讀 就任 就職 就近 就診 就緒 就學 就位 就義 就寢 就範 就餐 就座 就擒 就教 就地
            """
        ),
        (
            "我們會",
            """
            會合 會議 會見 會談 會員 會長 會計 會同 會場 會前 會後 會上 會晤 會戰 會餐 會師 會意 會審
            會面 會館 會診 會眾 會客 會商 會考 會心 會費 會社 會期 會堂 會務 會所 會友 會錯意 會話 會籍
            """
        ),
        (
            "那我就會",
            """
            會我 會你 會妳 會您 會他 會她 會它 會老朋友 會各路好手 會誰 會人家 會大家 會高手
            """
        ),
        (
            "我要",
            """
            要求 要素 要緊 要害 要命 要點 要道 要領 要犯 要職 要員 要義 要價 要件 要回 要到 要好 要塞
            要聞 要錢 要債 要飯 要人 要臉
            """
        ),
        ("他也能", "能力 能量 能源 能耐 能手 能幹 能者 能人 能言善道 能屈能伸 能文能武 能歌善舞"),
        ("他在", "在乎 在意 在場 在職 在座 在位 在世 在野 在逃 在學 在線"),
        (
            "我想去",
            """
            去年 去過 去處 去路 去掉 去除 去留 去職 去勢 去皮 去殼 去骨 去角質 去世 去逝 去中心化
            去霉氣 去晦氣 去火氣 去寒氣 去濕氣 去油膩 去污漬 去腥味 去味道
            """
        ),
        ("他被", "被子 被單 被窩 被套 被褥 被動 被告 被害 被俘"),
        ("我把", "把關 把脈 把尿 把屎 把手 把風 把柄 把戲 把玩 把持 把守 把握 把妹"),
        ("我再", "再三 再生 再婚"),
        ("我們都", "都市 都城 都會區"),
        ("我也", "也許"),
        ("我從", "從前 從小 從事 從來 從未 從優 從寬 從簡 從業 從軍 從政 從容 從屬 從嚴"),
        ("他才", "才華 才藝 才女 才子 才情 才氣 才幹 才智"),
    ]

    @Test("a word that begins with the character keeps it", arguments: beginnings)
    func wordsThatBeginWithIt(before: String, words: String) throws {
        let rule = try Self.alone.get()
        let character = try #require(before.last)
        for word in words.split(whereSeparator: \.isWhitespace) {
            // Said once more on top of that, nothing says which of them is over.
            for heard in ["\(before)\(word)的事", "\(before)\(character)\(word)的事"] {
                #expect(try rule.run(heard).rendered == heard)
            }
        }
    }

    /// Words that end in a character, and what may follow them that begins with it.
    private static let endings: [(String, String)] = [
        (
            """
            需要 必要 主要 重要 首要 只要 不要 想要 綱要 摘要 緊要 簡要 扼要 次要 險要 概要 提要 紀要
            政要 索要 討要 必須要 顯要 精要 切要 切記要
            """,
            "要看"
        ),
        (
            """
            成就 遷就 將就 屈就 造就 俯就 功成名就 一蹴而就 高就 低就 半推半就 低不就 練就 鑄就
            """,
            "就這樣"
        ),
        ("服從 順從 聽從 侍從 隨從 盲從 屈從 遵從 信從 無從", "從這裡"),
        (
            """
            來自 出自 發自 源自 取自 各自 獨自 親自 擅自 私自 逕自 暗自 引自 摘自 選自 錄自 始自 兀自
            徑自 竟自 得自 學自 抄自 改自 改編自 轉載自 寄自 購自 緣自
            """,
            "自己"
        ),
        ("淹沒 出沒 埋沒 隱沒 沉沒 吞沒 湮沒 覆沒 辱沒 神出鬼沒", "沒有"),
    ]

    @Test("a word that ends in the character keeps it", arguments: endings)
    func wordsThatEndInIt(words: String, after: String) throws {
        let rule = try Self.alone.get()
        for word in words.split(whereSeparator: \.isWhitespace) {
            let heard = "\(word)\(after)"
            #expect(try rule.run(heard).rendered == heard)
        }
    }

    @Test("with the others: whatever one leaves, another finds the first time")
    func together() throws {
        let all = try Self.all.get()
        for (heard, written) in [
            ("我我會會去", "我會去"),
            ("這就就是就是這樣", "這就是這樣"),
            ("他就是就就是這樣", "他就是這樣"),
            ("如如果如果下雨", "如果下雨"),
            ("然，嗯，然後我們走了", "然後我們走了"),
            ("我會還呃還要再試", "我會還要再試"),
        ] {
            #expect(try all.run(heard).rendered == written)
            #expect(try all.run(written).rendered == written)
        }
    }

    @Test("what was left out is on record, and the recognised text can still be had")
    func recorded() throws {
        let heard = "我會還還要再試一次"
        let result = try Self.alone.get().run(heard)
        let changes = result.segments.filter(\.isChange)
        #expect(changes.map(\.text) == [""])
        #expect(changes.map { $0.edit?.original } == ["還"])
        #expect(changes.map { $0.edit?.ruleID } == [Rule.repeatedCharacter])
        #expect(result.original == heard)
        #expect(ChangeSummary(result).changes.map(\.original) == ["還"])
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
        let title = DictionaryEntry(
            canonical: "《她會會來》", aliases: ["她會會來"], category: "books")
        let pipeline = Pipeline(
            mode: .correct,
            resolver: DictionaryResolver(dictionary: TermDictionary(entries: [title])),
            ruleEngine: try Self.alone.get().ruleEngine)
        #expect(try pipeline.run("我在讀她會會來，他會會來").rendered == "我在讀《她會會來》，他會來")
    }
}
