import Foundation
import Testing

@testable import SayingTypeCore

@Suite("Script normalisation")
struct ScriptNormalizerTests {

    private let normalizer = ScriptNormalizer()

    @Test("converts Simplified to Traditional")
    func convertsSimplified() throws {
        let result = try normalizer.normalize("我昨天读奥德赛跟鼠疫")
        #expect(result.rendered == "我昨天讀奧德賽跟鼠疫")
        #expect(result.original == "我昨天读奥德赛跟鼠疫")
    }

    @Test("fixes the Simplified characters that real recognition mixed in")
    func fixesObservedMixedScript() throws {
        // Both of these came back from openai_whisper models on synthesised Mandarin audio:
        // 過 as 过, and 奧德賽 as 奥德塞.
        #expect(try normalizer.normalize("也是过").rendered == "也是過")
        #expect(try normalizer.normalize("奥德塞").rendered == "奧德塞")
    }

    @Test("text that is already Traditional is left completely alone")
    func traditionalIsUntouched() throws {
        let input = "我昨天讀《奧德賽》和《鼠疫》，我覺得卡繆對「荒謬」的處理跟《異鄉人》有點不同。"
        let result = try normalizer.normalize(input)
        #expect(result.rendered == input)
        #expect(result.segments.allSatisfy { $0.edit == nil }, "no edits should be recorded")
    }

    @Test("the one-to-many characters that conversion tools get wrong survive")
    func ambiguousCharactersSurvive() throws {
        // These are the classic hazards. Each already has the correct Traditional form, and
        // converting must not swap it for one of its siblings.
        let hazards = [
            "以後",  // 后 also means empress, and 后 -> 後 is the usual direction
            "乾淨",  // 干 maps to 乾, 幹 or 干 depending on meaning
            "主幹",
            "頭髮",  // 发 maps to 髮 or 發
            "發現",
            "這裡",  // 里 maps to 裡 or stays 里
            "公里",
            "麵包",  // 面 maps to 麵 or 面
            "面對",
            "松樹",  // 松 and 鬆 are distinct in Traditional
            "放鬆",
        ]
        for word in hazards {
            #expect(try normalizer.normalize(word).rendered == word, "\(word) was altered")
        }
    }

    @Test("conversion is idempotent")
    func idempotent() throws {
        var text = "我昨天读奥德赛跟鼠疫，软件网络视频"
        for _ in 0..<5 {
            text = try normalizer.normalize(text).rendered
        }
        #expect(text == "我昨天讀奧德賽跟鼠疫，軟件網絡視頻")
    }

    @Test("ICU converts the script but not the vocabulary, which is the dictionary's job")
    func vocabularyIsNotConverted() throws {
        // This is the documented division of labour. If ICU ever starts converting wording
        // too, the dictionary entries in global.yaml would become redundant and this test
        // would tell us.
        let result = try normalizer.normalize("软件网络视频程序")
        #expect(result.rendered == "軟件網絡視頻程序")
        #expect(result.rendered != "軟體網路影片程式")
    }

    @Test("Latin text and punctuation pass through unchanged")
    func latinUntouched() throws {
        let input = "I use Ollama, WhisperKit and ComfyUI."
        #expect(try normalizer.normalize(input).rendered == input)
    }

    @Test("an empty string is handled")
    func empty() throws {
        #expect(try normalizer.normalize("").rendered == "")
    }

    @Test("script conversion yields to the dictionary rather than overwriting it")
    func yieldsToDictionary() throws {
        var text = AnnotatedText(raw: "我读奥德赛")
        try text.replace(2..<5, with: "《奧德賽》", edit: Edit(layer: .dictionary, category: "books"))
        let result = try normalizer.normalize(text)
        // 读 outside the span is converted; the dictionary's span is not re-processed.
        #expect(result.rendered == "我讀《奧德賽》")
        #expect(result.original == "我读奥德赛")
    }

    @Test("the reverse direction works, for round-trip testing")
    func reverseDirection() throws {
        let toSimplified = ScriptNormalizer(direction: .traditionalToSimplified)
        #expect(try toSimplified.normalize("我讀奧德賽").rendered == "我读奥德赛")
    }
}

/// What the system's conversion did to text that needed nothing done to it, and what it
/// wrote that Taiwan does not. `docs/measurements.md` sections 22 and 31.
@Suite("Script normalisation leaves Traditional text alone")
struct TraditionalIsLeftAloneTests {

    private let normalizer = ScriptNormalizer()

    private func convert(_ text: String) -> String { normalizer.convert(text) }

    private static let words: [String] = {
        let file = repositoryRoot.appendingPathComponent("Tests/Fixtures/script/taiwan-words.txt")
        let text = (try? String(contentsOf: file, encoding: .utf8)) ?? ""
        return text.split(separator: "\n")
            .filter { !$0.hasPrefix("#") }
            .flatMap { $0.split(separator: " ") }
            .map(String.init)
    }()

    @Test("the sentence that was measured comes through as it was said")
    func theMeasuredSentence() {
        // It used to come out 他很沈默也不想乾擾別人.
        #expect(convert("他很沉默也不想干擾別人") == "他很沉默也不想干擾別人")
    }

    @Test("every word in the list survives inside a Traditional sentence")
    func wordsSurviveInASentence() {
        #expect(Self.words.count > 700)
        for word in Self.words {
            // In the clause that says what script this is, and in a clause of its own
            // that has to take the sentence's word for it.
            let within = "我們說\(word)這個詞"
            let beside = "這個詞是：\(word)。對嗎"
            #expect(convert(within) == within, "\(word)")
            #expect(convert(beside) == beside, "\(word)")
        }
    }

    @Test("a Simplified character strayed into Traditional text is converted, and nothing else")
    func strayCharacters() {
        #expect(convert("我們也是过去看的時候很沉默") == "我們也是過去看的時候很沉默")
        #expect(convert("這個干擾让我們很困擾") == "這個干擾讓我們很困擾")
    }

    @Test("a Traditional character is never rewritten, even where the system would")
    func traditionalCharactersStay() {
        // Two of its rules run the wrong way and write Simplified.
        #expect(convert("剃髮") == "剃髮")
        #expect(convert("生旦淨末丑") == "生旦淨末丑")
        #expect(convert("他说要剃髮") == "他說要剃髮")
    }

    // MARK: - Simplified text is still converted

    @Test("Simplified text is converted whole, the characters that are words in both scripts too")
    func simplifiedIsConverted() {
        #expect(convert("这个东西以后放在里面，干净一点") == "這個東西以後放在裡面，乾淨一點")
        #expect(convert("三天后我们在电影院见面") == "三天後我們在電影院見面")
        #expect(convert("看完电影后再说，本文采用新的标准") == "看完電影後再說，本文採用新的標準")
        #expect(convert("为什么女生都喜欢周末出去旅游") == "為什麼女生都喜歡週末出去旅遊")
    }

    /// The gate that was tried first, "convert only if the text has a character that is
    /// unmistakably Simplified", left these as they were. None has one.
    @Test("short Simplified text with no unmistakable character is still converted")
    func shortSimplified() {
        #expect(convert("什么") == "什麼")
        #expect(convert("怎么了") == "怎麼了")
        #expect(convert("那么好") == "那麼好")
        #expect(convert("里面有什么") == "裡面有什麼")
        #expect(convert("以后") == "以後")
        #expect(convert("几个") == "幾個")
    }

    @Test("each clause is judged by itself, and a clause that says little goes with the rest")
    func clauseByClause() {
        // Traditional, then a sentence in Simplified: an engine can change between them.
        #expect(
            convert("這個干擾很大，我們覺得很困擾，對大家都不好。后来我们发现这个问题还没有解决")
                == "這個干擾很大，我們覺得很困擾，對大家都不好。後來我們發現這個問題還沒有解決")
        // One stray character does not turn its clause: 影后 is not 影後.
        #expect(convert("後來皇后和天后都來了，还有影后") == "後來皇后和天后都來了，還有影后")
        // With nothing else to go on, one character is enough.
        #expect(convert("还有以后") == "還有以後")
        // The first clause has no character of either kind.
        #expect(convert("他很沉默，這讓我擔心") == "他很沉默，這讓我擔心")
        #expect(convert("怎么了，这是什么意思") == "怎麼了，這是什麼意思")
        #expect(convert("天后，她是這個時代的歌手") == "天后，她是這個時代的歌手")
    }

    // MARK: - What the system writes that Taiwan does not

    @Test("words Taiwan already writes that way are left, whatever script surrounds them")
    func guardedWords() {
        let simplified = [
            "他保持沉默，心情很沉重": "他保持沉默，心情很沉重",
            "他很了解木工，一目了然": "他很了解木工，一目了然",
            "结果还没有公布，明天正式宣布": "結果還沒有公布，明天正式宣布",
            "这次发布会的布置和布局": "這次發布會的布置和布局",
            "买了新家具，还有一张相片": "買了新家具，還有一張相片",
            "国家具有这个责任，不能只看真相片面的一部分": "國家具有這個責任，不能只看真相片面的一部分",
            "想办法挽回，挽救这段关系": "想辦法挽回，挽救這段關係",
            "写得淋漓尽致": "寫得淋漓盡致",
            "彷徨的时候": "彷徨的時候",
            "成本核算": "成本核算",
            "北京的胡同": "北京的胡同",
            "奇岩怪石和岩层": "奇岩怪石和岩層",
            "骨质疏松": "骨質疏鬆",
            "他是家里的老么": "他是家裡的老么",
            "佣金太高": "佣金太高",
            // 菸 is the table's, and Taiwan's for tobacco. The system alone wrote 煙斗.
            "靠着栏杆，戴着斗笠，抽着烟斗": "靠著欄杆，戴著斗笠，抽著菸斗",
        ]
        for (said, expected) in simplified {
            #expect(convert(said) == expected, "\(said)")
        }
        // And with nothing around them to say what script they are in.
        for word in ["沉默", "了解", "公布", "家具", "相片", "挽回", "淋漓", "核算", "寒舍", "老么"] {
            #expect(convert(word) == word, "\(word)")
        }
    }

    @Test("舍 stays a building unless it is something given up")
    func buildingsAndSacrifices() {
        #expect(convert("欢迎光临寒舍，农舍旁边是鸡舍和宿舍") == "歡迎光臨寒舍，農舍旁邊是雞舍和宿舍")
        #expect(convert("舍不得，难以取舍，只好舍弃") == "捨不得，難以取捨，只好捨棄")
        #expect(convert("四舍五入，依依不舍") == "四捨五入，依依不捨")
        #expect(convert("宿舍不得进入") == "宿舍不得進入")
    }

    @Test("a change is still made where it is right")
    func guardsThatAllow() {
        #expect(convert("写了一副挽联") == "寫了一副輓聯")
        #expect(convert("漓江的水") == "灕江的水")
        // 沈 is a surname and a city, and neither is 沉.
        #expect(convert("沈阳的沈先生") == "瀋陽的沈先生")
        // 瞭 is written by Simplified text where it is meant, and is not touched.
        #expect(convert("瞭望台") == "瞭望台")
    }

    @Test("喂 said to someone is not 餵")
    func callingOut() {
        #expect(convert("喂，你好") == "喂，你好")
        #expect(convert("喂") == "喂")
        #expect(convert("喂喂喂，听得到吗") == "喂喂喂，聽得到嗎")
        #expect(convert("我要去喂猫") == "我要去餵貓")
        #expect(convert("记得喂") == "記得餵")
    }

    @Test("every result is the character given, the system's, or the table's for a phrase there")
    func nothingIsInvented() throws {
        let system = { (text: String) -> String in
            let mutable = NSMutableString(string: text) as CFMutableString
            CFStringTransform(mutable, nil, "Simplified-Traditional" as CFString, false)
            return mutable as String
        }
        let table = try #require(PhraseTable.shipped)
        let alone = ScriptNormalizer(phrases: nil)
        let toSimplified = ScriptNormalizer(direction: .traditionalToSimplified)
        for word in Self.words {
            let folded = toSimplified.convert(word)
            for text in [word, "这个\(word)很好", "我們說\(word)這個詞", "这个\(folded)很好"] {
                let (given, offered, result) = (
                    Array(text), Array(system(text)), Array(convert(text))
                )
                #expect(result.count == given.count)
                // The system's, in the form Taiwan writes that character.
                let formed = offered.map { TaiwanSpellings.forms[$0] ?? $0 }
                for index in result.indices {
                    let phrases = [table, TaiwanSpellings.words].flatMap {
                        $0.readings(at: index, in: given, where: { _ in true })
                    }
                    #expect(
                        result[index] == given[index] || result[index] == formed[index]
                            || phrases.contains { $0.written == result[index] }
                            || (given[index] == "里" && result[index] == "裡"),
                        "\(text) at \(index)")
                }
                // And with no table there are only the first two.
                let plain = Array(alone.convert(text))
                #expect(
                    plain.indices.allSatisfy {
                        plain[$0] == given[$0] || plain[$0] == formed[$0]
                    }, "\(text)")
            }
        }
    }

    @Test("converting twice is converting once")
    func idempotentEverywhere() {
        let toSimplified = ScriptNormalizer(direction: .traditionalToSimplified)
        for word in Self.words {
            for text in [word, toSimplified.convert(word), "这个\(toSimplified.convert(word))很好"] {
                let once = convert(text)
                #expect(convert(once) == once, "\(text)")
            }
        }
    }

    // MARK: - How a character is told apart

    @Test("a character Taiwan writes is not evidence of Simplified text")
    func whatCountsAsSimplified() {
        for character in "这个们说来时国学为" {
            #expect(ScriptNormalizer.isSimplifiedOnly(character), "\(character)")
        }
        // The system converts every one of these standing alone, and each is a word.
        for character in "干后么几斗云舍征采范杰" {
            #expect(!ScriptNormalizer.isSimplifiedOnly(character), "\(character)")
        }
        // Neither script's alone.
        for character in "我的是不人在有" {
            #expect(!ScriptNormalizer.isSimplifiedOnly(character), "\(character)")
        }
    }

    @Test("a term is listed under every spelling conversion can leave it in")
    func spellings() {
        // Left alone in a Traditional sentence, converted in a Simplified one.
        #expect(normalizer.spellings(of: "后里區").isSuperset(of: ["后里區", "後里區"]))
        #expect(normalizer.spellings(of: "卡繆") == ["卡繆"])
        #expect(normalizer.spellings(of: "WhisperKit") == ["WhisperKit"])
    }
}
