import Foundation
import Testing

@testable import SayingTypeCore

/// Sentences invented for these tests, one second apart, typed as written.
private func kept(_ texts: [String], from start: Int = 0) -> [KeptSentence] {
    texts.enumerated().map { index, text in
        KeptSentence(
            date: Date(timeIntervalSince1970: 1_800_000_000 + Double(start + index)), text: text,
            recognised: text, reachedCursor: true, engine: "an-engine", mode: "correct",
            profile: "writing", result: AnnotatedText(raw: text))
    }
}

private let dictionary = TermDictionary(entries: [
    DictionaryEntry(canonical: "奧拉馬", category: "people"),
    DictionaryEntry(canonical: "《鼠疫》", aliases: ["鼠疫"], category: "books"),
    DictionaryEntry(canonical: "程式碼", category: "programming"),
])

private let sentences = kept([
    "今天寫程式寫到很晚",
    "這個程式跑得很慢",
    "程式裡面有一個錯",
    "我把程式交出去了",
    "新的程式明天上線",
    "這座城市晚上很安靜",
    "我喜歡這座城市",
    "葛羅瑞亞說今天下雨",
    "我跟葛羅瑞亞約好了",
    "葛羅瑞亞的貓很胖",
    "昨天去歐拉馬那裡開會",
    "歐拉馬說報告寫好了",
    "這個計畫花了數億元",
    "資料庫很大",
    "資料庫要備份",
    "把資料庫打開",
    "資料庫壞了",
    "新的資料庫",
    "舊的資料庫",
    "資料褲壞掉了",
    "我用 SwiftUI 寫介面",
    "SwiftUI 很好用",
    "swiftui 的文件",
])

@Suite("Counting what was said")
struct UsageReportTests {

    let report = UsageReport(sentences, dictionary: dictionary)

    @Test("the words used most are counted, and English words whatever their capitals")
    func words() {
        #expect(report.sentences == sentences.count)
        #expect(
            Array(report.words.prefix(2)) == [
                UsageReport.Tally(text: "資料庫", count: 6), UsageReport.Tally(text: "程式", count: 5),
            ])
        #expect(report.latinWords == [UsageReport.Tally(text: "SwiftUI", count: 3)])
        // Single characters are not words here.
        #expect(!report.words.contains { $0.text.count < 2 })
    }

    @Test("words that sound the same and are written otherwise are put side by side")
    func soundAlikes() throws {
        let group = try #require(
            report.soundAlikes.first { $0.spellings.map(\.text) == ["程式", "城市"] })
        #expect(group.spellings.map(\.count) == [5, 2])
        // A few pieces of each, the newest first, to see which was meant.
        #expect(group.spellings[0].examples.count == 3)
        #expect(group.spellings[0].examples.first == "新的【程式】明天上線")
        #expect(group.spellings[1].examples == ["我喜歡這座【城市】", "這座【城市】晚上很安靜"])
    }

    @Test("a name the segmenter does not know comes up as a run, without its pieces")
    func runs() {
        #expect(report.runs.contains(UsageReport.Tally(text: "葛羅瑞亞", count: 3)))
        #expect(!report.runs.contains { $0.text == "葛羅瑞" || $0.text == "羅瑞亞" })
        // Nor a run round a word, 這座城市 giving 座城市, or what the dictionary has.
        #expect(!report.runs.contains { $0.text.hasSuffix("說") || $0.text.hasPrefix("跟") })
        #expect(!report.runs.contains { $0.text == "座城市" })
        let known = UsageReport(
            kept(["奧拉馬說好", "去奧拉馬那裡", "奧拉馬來了"]), dictionary: dictionary)
        #expect(!known.runs.contains { $0.text == "奧拉馬" })
    }

    @Test("a run that sounds like a dictionary term and is written otherwise is proposed")
    func nearTerms() throws {
        let miss = try #require(report.nearTerms.first { $0.written.text == "歐拉馬" })
        #expect(miss.soundsLike == "奧拉馬")
        #expect(miss.category == "people")
        #expect(miss.written.count == 2)
        #expect(miss.similarity >= PhoneticMatcher.candidateThreshold)
        #expect(miss.written.examples.first == "【歐拉馬】說報告寫好了")
        // Two syllables are proposed only when they sound the same, and an ordinary
        // word is said to be one.
        let short = try #require(report.nearTerms.first { $0.written.text == "數億" })
        #expect(short.soundsLike == "鼠疫")
        #expect(short.isOrdinaryWord)
        // Nothing across the middle of a word: 程式明, out of 新的程式明天上線, sounds
        // nearly like 程式碼 and is no word anybody said.
        #expect(!report.nearTerms.contains { $0.written.text == "程式明" })
    }

    @Test("a run that sounds like a word said often, and is used less, is proposed")
    func nearWords() throws {
        let miss = try #require(report.nearWords.first { $0.written.text == "資料褲" })
        #expect(miss.soundsLike == "資料庫")
        #expect(miss.targetCount == 6)
        #expect(miss.category == nil)
        // The frequent word is never proposed over the rare one.
        #expect(!report.nearWords.contains { $0.written.text == "資料庫" })
    }

    @Test("what the dictionary and the rules changed is counted, and what had no record")
    func changes() {
        func corrected(_ at: Int) -> KeptSentence {
            KeptSentence(
                date: Date(timeIntervalSince1970: 1_900_000_000 + Double(at)),
                text: "我讀卡繆", recognised: "我读卡缪", reachedCursor: true,
                engine: "an-engine", mode: "correct", profile: "writing",
                result: AnnotatedText(segments: [
                    Segment(text: "我"),
                    Segment(
                        text: "讀",
                        edit: Edit(
                            original: "读", layer: .script,
                            ruleID: "script.Simplified-Traditional")),
                    Segment(
                        text: "卡繆",
                        edit: Edit(original: "卡缪", layer: .dictionary, category: "people")),
                ]))
        }
        var unrecorded = corrected(9)
        unrecorded.result = nil
        let report = UsageReport(
            [corrected(0), corrected(1), unrecorded], dictionary: dictionary)
        #expect(
            report.corrections == [
                UsageReport.Correction(
                    original: "卡缪", written: "卡繆", layer: .dictionary, source: "people",
                    count: 2)
            ])
        #expect(report.routine[.script] == 2)
        #expect(report.unexplained == 1)
        #expect(report.rendered.contains("卡缪 → 卡繆（字典 people）2 次"))
    }

    @Test("the printed report has every part, and says it wrote nothing")
    func printed() {
        let text = report.rendered
        #expect(text.hasPrefix("保留的句子：\(sentences.count) 句"))
        for heading in ["最常用的詞", "念起來一樣、寫法不同的詞", "念起來像字典裡的詞", "念起來像你常說的詞", "字典和規則改得最多的"] {
            #expect(text.contains(heading), "\(heading)")
        }
        #expect(text.contains("程式 5／城市 2"))
        #expect(text.contains("沒有寫進任何檔案"))
        #expect(UsageReport([], dictionary: dictionary).rendered.hasPrefix("保留的句子：0 句"))
    }

    @Test("a piece of a sentence is cut round what was found, and says where it was cut")
    func examples() {
        let text = Array("一二三四五六七八九十甲乙丙丁戊己庚辛壬癸")
        #expect(UsageReport.example(text, at: 10, length: 2, room: 3) == "…八九十【甲乙】丙丁戊…")
        #expect(UsageReport.example(text, at: 0, length: 1, room: 2) == "【一】二三…")
        #expect(UsageReport.example(Array("第一行\n第二行"), at: 4, length: 2) == "第一行 【第二】行")
    }

    @Test("nothing confusable is ever told apart by the classes that decide what to compare")
    func soundClasses() {
        for set in PhoneticMatcher.confusableInitials {
            let codes = Set(set.map { SoundClass.code(Syllable(initial: $0, final: "a", tone: 1)) })
            #expect(codes.count == 1, "\(set)")
        }
        for set in PhoneticMatcher.confusableFinals {
            let codes = Set(set.map { SoundClass.code(Syllable(initial: "b", final: $0, tone: 1)) })
            #expect(codes.count == 1, "\(set)")
        }
        // A tone is no part of a class.
        #expect(
            SoundClass.code(Syllable(initial: "k", final: "u", tone: 4))
                == SoundClass.code(Syllable(initial: "k", final: "u", tone: 1)))
    }
}
