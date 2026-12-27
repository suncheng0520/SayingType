import Foundation
import Testing

@testable import SayingTypeCore

/// What conversion does with where words end, with 里, and with the forms of characters
/// the system writes and Taiwan does not. `docs/measurements.md` section 67.
@Suite("Conversion, word by word")
struct WordDivisionTests {

    private let normalizer = ScriptNormalizer()
    private let systemAlone = ScriptNormalizer(phrases: nil)

    private func check(_ said: KeyValuePairs<String, String>) {
        for (heard, expected) in said {
            let written = normalizer.convert(heard)
            #expect(written == expected, "\(heard)")
            #expect(normalizer.convert(written) == written, "a second time: \(heard)")
        }
    }

    // MARK: - The form of a character

    @Test("a character is written in the form Taiwan writes, with the table or without")
    func forms() {
        let said: KeyValuePairs = [
            "请开启这个功能，然后重新启动": "請開啟這個功能，然後重新啟動",
            "启用之后给我很多启发": "啟用之後給我很多啟發",
            "竖起大拇指": "豎起大拇指",
            "把钩子挂在墙上": "把鉤子掛在牆上",
            "还在酝酿": "還在醞釀",
            "鳄鱼": "鱷魚",
        ]
        check(said)
        for (heard, expected) in said {
            #expect(systemAlone.convert(heard) == expected, "\(heard)")
        }
        // Written so by the person, it is theirs.
        #expect(normalizer.convert("這是啓蒙時期的書") == "這是啓蒙時期的書")
    }

    // MARK: - 里

    @Test("里 after a thing is inside it")
    func inside() {
        check([
            "公司里的同事都很好": "公司裡的同事都很好",
            "书里写的，歌里唱的": "書裡寫的，歌裡唱的",
            "钥匙放在包包里": "鑰匙放在包包裡",
            "群组里有人在问": "群組裡有人在問",
            "系统里查不到这笔订单": "系統裡查不到這筆訂單",
            "这三天里发生了很多事": "這三天裡發生了很多事",
            "函数里少了一个参数": "函數裡少了一個參數",
            // 里查 and 里加 are names in the table.
            "在资料库里查了很久": "在資料庫裡查了很久",
            "群组里加了三个人": "群組裡加了三個人",
            "山谷里很凉": "山谷裡很涼",
            "卡里没有钱了": "卡裡沒有錢了",
            "在 Excel 里打开": "在 Excel 裡打開",
            "便当里有鱼，栏位里没有字": "便當裡有魚，欄位裡沒有字",
            "写在《异乡人》里": "寫在《異鄉人》裡",
            // What the system and the table had right already.
            "心里和家里，这里和那里": "心裡和家裡，這裡和那裡",
            "在海里游泳": "在海裡游泳",
        ])
    }

    @Test("a term with 里 in it is found, whichever way the sentence had it written")
    func termsWithIt() {
        // What stands before it decides, and the dictionary asks about the term alone.
        for term in ["里見", "裡見", "里见"] {
            let spellings = normalizer.spellings(of: term)
            #expect(spellings.isSuperset(of: ["里見", "裡見"]), "\(term)")
        }
        #expect(!normalizer.spellings(of: "奧德賽").contains { $0.contains("裡") })
    }

    @Test("里 is left where it is a distance, a neighbourhood or part of a name")
    func notInside() {
        check([
            "离这里还有三公里": "離這裡還有三公里",
            "三公里外有一家店": "三公里外有一家店",
            "十里外都听得到": "十里外都聽得到",
            "走了十里路，又走了几里": "走了十里路，又走了幾里",
            "跑了 5 里": "跑了 5 里",
            "我们这个里的里长很热心": "我們這個里的里長很熱心",
            "里民大会在晚上，记得参加里民大会": "里民大會在晚上，記得參加里民大會",
            "水里乡在南投": "水里鄉在南投",
            "邻里之间互相帮忙": "鄰里之間互相幫忙",
            "阿里山的日出": "阿里山的日出",
            "哈里王子去了新德里": "哈里王子去了新德里",
            "莫里斯住在布里斯本": "莫里斯住在布里斯本",
            // In no list, and cut into single characters by the system.
            "伊里亚德的故事": "伊里亞德的故事",
            "帕里斯把海伦带走了": "帕里斯把海倫帶走了",
        ])
    }

    // MARK: - Where a word ends

    @Test("of two phrases that disagree, the one made of whole words is believed")
    func disputes() {
        check([
            "重复次数太多了": "重複次數太多了",
            "不要重复交易": "不要重複交易",
            "农历年快到了": "農曆年快到了",
            "剪发的人很多": "剪髮的人很多",
            "打开转向导航": "打開轉向導航",
            "软体制造商": "軟體製造商",
        ])
    }

    @Test("a whole word the system does not know is taken from the table")
    func wholeWords() {
        check([
            "这件事我不太后悔": "這件事我不太後悔",
            "只录制显示的画面": "只錄製顯示的畫面",
            "前面要回转": "前面要迴轉",
            // Where 太后 is the word, it stays.
            "太后的故事": "太后的故事",
        ])
    }

    @Test("a phrase of two that only keeps a character is believed when it is one word")
    func keptWords() {
        check([
            "他很有文采，读过尼采": "他很有文采，讀過尼采",
            "戴着斗笠的游牧民族": "戴著斗笠的游牧民族",
            // The same characters, met by accident.
            "本文采用新的标准": "本文採用新的標準",
        ])
    }

    @Test("后 is after, unless it is certainly someone")
    func after() {
        check([
            "看完电影后再说，三天后见": "看完電影後再說，三天後見",
            "5天后到期，过了几天后才知道": "5天後到期，過了幾天後才知道",
            "听完这首歌后很感动": "聽完這首歌後很感動",
            "合影后大家就散了": "合影後大家就散了",
            "她是最佳影后": "她是最佳影后",
            "王后跟国王，皇后跟太后": "王后跟國王，皇后跟太后",
        ])
    }

    // MARK: - Words neither source has

    @Test("what people say every day and neither source knows")
    func ownWords() {
        check([
            "时间抓得很准": "時間抓得很準",
            "天气预报准不准": "天氣預報準不準",
            "这个秤不太准": "這個秤不太準",
            "我很困想睡觉": "我很睏想睡覺",
            "我去冲个澡，再冲一杯咖啡": "我去沖個澡，再沖一杯咖啡",
            "先用水冲干净": "先用水沖乾淨",
            "问卷发下去了，考卷发下来了": "問卷發下去了，考卷發下來了",
            "回转寿司跟面线": "迴轉壽司跟麵線",
            "一切回复正常，我再回复你": "一切回復正常，我再回覆你",
            "请系安全带": "請繫安全帶",
            "发卡银行打来的": "發卡銀行打來的",
            "两周内完成，四周内部整修": "兩週內完成，四周內部整修",
        ])
    }

    @Test("and not where they are part of another word")
    func ownWordsInsideOthers() {
        check([
            "他来得很准时，算得很准确": "他來得很準時，算得很準確",
            "他不准我出门，这里不准停车": "他不准我出門，這裡不准停車",
            "这件事很困难，也很困扰我": "這件事很困難，也很困擾我",
            "他被困在电梯里": "他被困在電梯裡",
            "他很冲动，往前冲就对了": "他很衝動，往前衝就對了",
        ])
    }

    @Test("a clock or a hand beside a word that begins with 表")
    func clocks() {
        check([
            "歌手表演得很好，选手表现也很好": "歌手表演得很好，選手表現也很好",
            "请举手表决，他挥手表示同意": "請舉手表決，他揮手表示同意",
            "时钟表情，闹钟表情": "時鐘表情，鬧鐘表情",
            "对手表面上很客气": "對手表面上很客氣",
            "我的手表现在停了，手表明天会修好": "我的手錶現在停了，手錶明天會修好",
            "七点钟表演就开始了": "七點鐘表演就開始了",
            "三点钟表示要走了": "三點鐘表示要走了",
            "钟表店在对面": "鐘錶店在對面",
            "手表坏了": "手錶壞了",
        ])
    }

    @Test("spellings of the table that Taiwan does not use every day")
    func bookish() {
        check([
            "资料已经销毁了": "資料已經銷毀了",
            "并为大家准备了点心": "並為大家準備了點心",
            "合并为一个": "合併為一個",
            "一个中年人": "一個中年人",
            "琴弦断了": "琴弦斷了",
        ])
    }

    // MARK: - The division itself

    @Test("Simplified text is divided by the Simplified lexicon, whatever the Mac's language")
    func division() {
        let text = Array("这件事很困难")
        let words = WordDivision(of: text)
        #expect(words.isWhole(from: 4, length: 2), "困难")
        #expect(words.isOneWord(from: 4, length: 2))
        #expect(!words.isWhole(from: 3, length: 2), "很困")
        #expect(words.isWhole(from: 3, length: 3), "很 and 困难")
        #expect(!words.isOneWord(from: 3, length: 3))
        // A clause is divided the same whatever was said before it.
        let twice = WordDivision(of: Array("问卷发下去了，考卷发下来了"))
        #expect(twice.isOneWord(from: 7, length: 2), "考卷")
        // Nothing to divide, and characters outside the plane most text is in.
        #expect(!WordDivision(of: []).isWhole(from: 0, length: 1))
        let emoji = WordDivision(of: Array("👍🏽很困难"))
        #expect(emoji.isOneWord(from: 2, length: 2))
    }
}
