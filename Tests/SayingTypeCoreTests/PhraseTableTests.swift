import CryptoKit
import Foundation
import Testing

@testable import SayingTypeCore

/// OpenCC's table of phrases, and how far it is believed. `docs/measurements.md`
/// section 33.
@Suite("The table of phrases")
struct PhraseTableTests {

    private let normalizer = ScriptNormalizer()
    private let systemAlone = ScriptNormalizer(phrases: nil)

    private func convert(_ text: String) -> String { normalizer.convert(text) }

    // MARK: - The files

    @Test("the table comes with the package, and is the one that was published")
    func shipped() throws {
        let folder = try #require(PhraseTable.shippedFolder)
        #expect(try #require(PhraseTable.shipped).count == 49_238)
        // OpenCC ver.1.4.2, commit 025f371dc76b598d77384fbdab90c937471844d8, unmodified.
        // A change to either file is a decision to be measured again, not an edit.
        let published = [
            PhraseTable.phrasesFile:
                "f6eab5e5c6dd7640597878d3dfc6599ee1279d2bc91561eadd8e114194e2925a",
            PhraseTable.variantsFile:
                "e187278e119c427ca561180ac5da5b20e9f8681190458f35c327ce499e95a6a5",
        ]
        for (name, expected) in published {
            let data = try Data(contentsOf: folder.appendingPathComponent(name))
            let digest = SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
            #expect(digest == expected, "\(name)")
        }
        // Apache-2.0 asks that its text travel with what it covers.
        #expect(
            FileManager.default.fileExists(atPath: folder.appendingPathComponent("LICENSE").path))
    }

    @Test("a table is read from text: the first spelling, comments skipped")
    func reading() {
        let table = PhraseTable(
            phrases: "# a comment\n重复\t重複\n不准\t不準 不准\n里\t裏\n长短不一\t長短\n",
            variants: "# a comment\n裏\t裡\n梁\t梁\n")
        // One character is not a phrase, and a spelling of another length cannot be used.
        #expect(table.count == 2)
        let found = table.matches(in: Array("他重复说不准"), where: { _ in true })
        #expect(found.map(\.start) == [1, 4])
        #expect(found.map { String($0.written) } == ["重複", "不準"])
    }

    @Test("the longest phrase from the left is the one found")
    func longestFirst() throws {
        let table = try #require(PhraseTable.shipped)
        let found = table.matches(in: Array("三天后见"), where: { _ in true })
        #expect(found.first.map { String($0.written) } == "三天後")
        // And a phrase is not found where part of it may not be touched.
        #expect(table.matches(in: Array("三天后见"), where: { $0 != 1 }).first?.start != 0)
    }

    // MARK: - What it is for

    @Test("words the system has no rule for are spelled as they are written")
    func whatItKnows() {
        let said = [
            "重复一次，干嘛这样": "重複一次，幹嘛這樣",
            "农历新年吃泡面": "農曆新年吃泡麵",
            "我有两只猫，还有这只狗": "我有兩隻貓，還有這隻狗",
            "回复他的信": "回覆他的信",
            "这个周末我们去旅游，头发很干": "這個週末我們去旅遊，頭髮很乾",
            "柜台上有一盏台灯": "櫃檯上有一盞檯燈",
            "汤太咸了，下面条给他吃": "湯太鹹了，下麵條給他吃",
            "系统的关系，联系他，系鞋带": "系統的關係，聯繫他，繫鞋帶",
            "窗明几净，一干人等": "窗明几淨，一干人等",
        ]
        for (heard, expected) in said {
            #expect(convert(heard) == expected, "\(heard)")
        }
        // What the system does alone, which is what was typed before.
        #expect(systemAlone.convert("重复一次") == "重復一次")
        #expect(systemAlone.convert("农历新年吃泡面") == "農歷新年吃泡面")
    }

    @Test("Traditional text is not looked up at all")
    func onlySimplified() {
        // Wrong or not, it is what was written, and it is Traditional.
        let written = "我們重復了一次，這個平臺的傢俱還沒有公佈"
        #expect(convert(written) == written)
        #expect(convert("這個周末我們去旅游") == "這個周末我們去旅游")
    }

    // MARK: - Where it is not believed

    @Test("its bookish spellings are refused, and the plain character stays")
    func bookish() {
        let said = [
            "我在台北的平台上看到舞台，买了一台电脑": "我在台北的平台上看到舞台，買了一台電腦",
            "台风来了，柜台没有人": "颱風來了，櫃檯沒有人",
            "丈母娘很生气": "丈母娘很生氣",
            "全彩印刷，剪彩的彩带": "全彩印刷，剪綵的彩帶",
            "空气污染很严重": "空氣污染很嚴重",
            "他背着我偷偷去，挨了一顿骂": "他背著我偷偷去，挨了一頓罵",
            "买了新家具，他克制不住": "買了新家具，他克制不住",
            "老师不准我们出去": "老師不准我們出去",
            "朱红色的门，朱砂痣": "朱紅色的門，硃砂痣",
        ]
        for (heard, expected) in said {
            #expect(convert(heard) == expected, "\(heard)")
        }
    }

    @Test("a character Taiwan seldom writes does not replace one it writes all the time")
    func uncommon() {
        // 嫋, 淩, 闇 and 鵰 are what the table has for these.
        #expect(convert("袅袅炊烟") == systemAlone.convert("袅袅炊烟"))
        #expect(convert("一箭双雕") == "一箭雙雕")
        #expect(convert("偏信则暗") == "偏信則暗")
        // Leaving a character as it is, is another matter: that is a name being kept.
        #expect(convert("范仲淹写的文章") == "范仲淹寫的文章")
    }

    @Test("where the system's spelling is Taiwan's, the system's stands")
    func systemPreferred() {
        #expect(convert("叹为观止，天气很潮湿") == "嘆為觀止，天氣很潮濕")
        #expect(convert("电线杆旁边有人挥杆") == "電線桿旁邊有人揮桿")
        #expect(convert("蛋卷和春卷，拉链坏了") == "蛋捲和春捲，拉鍊壞了")
        // 欄杆 is one of the few that keeps 杆, and has its own guard.
        #expect(convert("靠着栏杆") == "靠著欄杆")
    }

    // MARK: - Phrases found where there are none

    @Test("a short phrase cannot keep a character the system would change")
    func shortPhrasesDoNotKeep() {
        // 影后, 天后, 海里 and 文采 are all in the table, to be left as they are.
        #expect(convert("看完电影后再说") == "看完電影後再說")
        #expect(convert("今天后来我就回家了，明天后天都可以") == "今天後來我就回家了，明天後天都可以")
        #expect(convert("在海里游泳要小心") == "在海裡游泳要小心")
        #expect(convert("本文采用新的标准") == "本文採用新的標準")
    }

    @Test("a phrase that changes one character and keeps another is taken whole")
    func takenWhole() {
        // Half of it was 菸鬥.
        #expect(convert("抽着烟斗") == "抽著菸斗")
    }

    @Test("where another reading of the table agrees with the system, the system stands")
    func anotherReading() {
        // 他钟 is in the table, for his clock, and so is 钟爱.
        #expect(convert("他钟爱这本书") == "他鍾愛這本書")
        #expect(convert("三点钟见") == "三點鐘見")
        // The price: 只会 is a phrase too, so this 只 stays the system's, as it was before
        // there was a table. It should be 這隻會叫.
        #expect(convert("只有这只会叫") == "只有這只會叫")
    }

    // MARK: - Everyday sentences

    private static let sentences: [String] = {
        let file = repositoryRoot.appendingPathComponent(
            "Tests/Fixtures/script/everyday-sentences.txt")
        let text = (try? String(contentsOf: file, encoding: .utf8)) ?? ""
        return text.split(whereSeparator: \.isNewline).filter { !$0.hasPrefix("#") }.map(
            String.init)
    }()

    @Test("everyday sentences come back as Taiwan writes them, from either script")
    func everydaySentences() {
        #expect(Self.sentences.count > 200)
        let toSimplified = ScriptNormalizer(direction: .traditionalToSimplified)
        for sentence in Self.sentences {
            #expect(convert(toSimplified.convert(sentence)) == sentence, "\(sentence)")
            #expect(convert(sentence) == sentence, "\(sentence)")
        }
    }

    @Test("the table is why: the system alone gets a fifth of them wrong")
    func withoutTheTable() {
        let toSimplified = ScriptNormalizer(direction: .traditionalToSimplified)
        let wrong = Self.sentences.count {
            systemAlone.convert(toSimplified.convert($0)) != $0
        }
        #expect(wrong > 15)
    }

    @Test("converting twice is converting once")
    func idempotent() {
        let toSimplified = ScriptNormalizer(direction: .traditionalToSimplified)
        for sentence in Self.sentences {
            let once = convert(toSimplified.convert(sentence))
            #expect(convert(once) == once, "\(sentence)")
        }
    }
}
