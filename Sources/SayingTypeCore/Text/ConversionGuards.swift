/// Where conversion to Traditional would write something Taiwan does not.
///
/// Two things offer a spelling: ICU, which is the system's conversion, and the table of
/// phrases, which is OpenCC's. Each is wrong in its own way. ICU has too few words and
/// falls back on one spelling per character. The table has the words, and spells some of
/// them as a dictionary would and a person in Taiwan does not: 平臺, 傢俱, 剋制, 丈母孃.
///
/// These are objections, not replacements. A guard can only stop a character from being
/// changed, so that the character the engine wrote stays; it cannot put a third character
/// in. That keeps this from growing into another converter, and it means the worst a wrong
/// entry can do is leave a character as it was heard. Where the two sources disagree,
/// `prefersSystem` can say which of them to believe, and that is all it can say. The few
/// spellings that neither source has are in `TaiwanSpellings`, and should stay few.
///
/// An entry belongs here when the word is already what Taiwan writes and the version
/// offered is wrong or unusual there: 沈默, 傢具, 像片, 輓回. It does not belong here when
/// both spellings are at home in Taiwan and the other one was merely picked (慾望 for
/// 欲望, 藉口 for 借口, 兇手 for 凶手). And it does not belong here if the same two
/// characters can meet across a word boundary with the other meaning: 天后 would be an
/// entry, if 三天后 were not three days later. Each entry was checked against that, and
/// the ones that were dropped for it are in `docs/measurements.md` section 31. The table
/// has both 天后 and 三天后, which is the proper answer to that.
///
/// Personal names are not here either. 范, 于, 朴 and 杰 are converted as the ordinary
/// words they also are; a name belongs in the dictionary, whose terms conversion cannot
/// touch.
enum ConversionGuards {

    /// A change of one character that is right only inside certain words.
    struct Mapping {
        let from: Character
        let to: Character
        /// As they are offered. Empty when the change is never right.
        let rightIn: [[Character]]

        init(_ from: Character, _ to: Character, rightIn: [String] = []) {
            self.from = from
            self.to = to
            self.rightIn = rightIn.map(Array.init)
        }
    }

    static let mappings: [Mapping] = [
        // 沈 is a surname in Taiwan, and in Simplified text too. 沉 is 沉 in both.
        Mapping("沉", "沈"),
        // 了解 and 一目了然 are written so. 瞭 is kept by Simplified text where it is
        // meant, as in 瞭望, so a 了 is never one that needs restoring.
        Mapping("了", "瞭"),
        // 公布, 宣布, 發布, 布置, 布局: all standard with 布.
        Mapping("布", "佈"),
        Mapping("岩", "巖"),
        // 彷彿 came back as 徬彿, which is no word.
        Mapping("彷", "徬"),
        // 挽回, 挽救, 挽留. 輓 is for the dead.
        Mapping("挽", "輓", rightIn: ["輓聯", "輓歌", "輓詞", "哀輓"]),
        // 淋漓. 灕 is one river.
        Mapping("漓", "灕", rightIn: ["灕江"]),
        // 舍 is a building far more often than it is 捨, and the buildings cannot be
        // listed: 寒舍, 農舍, 雞舍, 館舍, 舍監. What is given up can.
        Mapping(
            "舍", "捨",
            rightIn: [
                "捨不得", "捨得", "不捨", "難捨", "取捨", "捨棄", "施捨", "割捨", "捨去", "捨掉",
                "捨己", "捨生", "捨命", "捨身", "捨近求遠", "捨本逐末", "四捨五入", "捨我其誰",
                "斷捨離", "喜捨",
            ]),

        // The rest are the table's. It writes the form a dictionary gives first, and
        // these are the ones where everyday writing in Taiwan keeps the plainer character.
        // 平台, 舞台, 台北, 一台: 臺 is the official form and nobody is wrong to want it,
        // which is what a personal dictionary is for. 颱 and 檯 are other changes and stay.
        Mapping("台", "臺"),
        Mapping("娘", "孃"),
        // 污染 is how the law itself is titled.
        Mapping("污", "汙"),
        Mapping("溪", "谿"),
        Mapping("庵", "菴"),
        Mapping("沾", "霑"),
        Mapping("夫", "伕"),
        Mapping("合", "閤"),
        // 背著 is behind someone's back far more often than it is carrying them.
        Mapping("背", "揹"),
        Mapping("挨", "捱"),
        Mapping("修", "脩", rightIn: ["束脩"]),
        // 全彩, 彩帶 and 彩球 are colour. 綵 is the silk that is cut and hung.
        Mapping("彩", "綵", rightIn: ["剪綵", "結綵", "掛綵"]),
        Mapping("朱", "硃", rightIn: ["硃砂", "硃批", "硃筆", "硃諭"]),
    ]

    /// A word as it is offered, beside the word Taiwan writes. The same length, and
    /// differing only where a character was changed that should have stayed.
    struct Word {
        let offered: [Character]
        let taiwan: [Character]

        init(_ offered: String, _ taiwan: String) {
            self.offered = Array(offered)
            self.taiwan = Array(taiwan)
            precondition(self.offered.count == self.taiwan.count)
        }
    }

    static let words: [Word] =
        [
            Word("傢具", "家具"),  // also 國家具有, which came back as 國傢具有
            Word("像片", "相片"),  // also 真相片面
            Word("覈算", "核算"),
            Word("衚衕", "胡同"),
            Word("闢邪", "辟邪"),
            Word("山嶽", "山岳"),
            Word("酥鬆", "疏鬆"),  // 骨質疏鬆
            Word("老麼", "老么"),
            Word("傭金", "佣金"),
            Word("欄桿", "欄杆"),
            Word("鬥笠", "斗笠"),
            Word("煙鬥", "煙斗"),
            Word("鬥篷", "斗篷"),
            Word("筋鬥", "筋斗"),
            // 里外 is inside and out, and 三公里外 is three kilometres away.
            Word("公裡", "公里"), Word("英裡", "英里"),
            // The table's.
            Word("傢俱", "家具"),
            Word("剋制", "克制"),
            // 不准 is forbidden and 不準 is inaccurate, and nothing here can tell which was
            // meant. Left as it was written, which is what was done before there was a table.
            Word("不準", "不准"),
        ] + "一二三四五六七八九十百千萬幾兩".map { Word("\($0)裡外", "\($0)里外") }

    // MARK: - Between the system and the table

    /// The system's character, beside the table's, where the system's is what Taiwan
    /// writes. 桿 is here because the table keeps 杆 for every pole and rod there is, and
    /// in Taiwan only a few are: 欄杆 has its own guard above.
    /// 箇中 is still written of a secret, and was found in 一个中年人.
    static let systemCharacters: [(system: Character, table: Character)] = [
        ("嘆", "歎"), ("濕", "溼"), ("槍", "鎗"), ("桿", "杆"), ("毀", "燬"), ("弦", "絃"),
        ("個", "箇"),
    ]

    /// How long a phrase that changes nothing has to be before it can keep a character
    /// the system would change. A phrase that changes one character and keeps another is
    /// taken whole at any length: half of 菸斗 is 菸鬥.
    ///
    /// Three. The table has 影后, 海里 and 文采 so that their second characters are left
    /// alone, and it finds them wherever those two characters meet: in 看完电影后再说, in
    /// 在海里游泳, in 本文采用. Each came out with a Simplified character left in it, in
    /// sentences the system alone had right, and 后 for "after" is in every other
    /// sentence anybody says. A phrase of three is seldom an accident.
    ///
    /// Nor is one of two that is a word by itself where it was found, which is how 尼采 and
    /// 斗笠 are kept. Unless the table has another spelling for it: 海里 is a word, and 海裡
    /// is what people say. And never for 后, which comes after everything: 歌后 is a word,
    /// and was found in 听完这首歌后.
    static let shortestPhraseThatKeeps = 3

    /// Words the system writes as Taiwan does and the table does not.
    static let systemWords: [[Character]] = [
        "蛋捲", "春捲", "拉鍊", "鐵鍊", "鍊子", "干貝", "采風", "並為",
    ].map(Array.init)

    /// Whether the system's spelling stands at `index`, where the table offers `written`.
    ///
    /// The table is believed by default: it knows the phrase and the system knows the
    /// character. It is not believed when it would put in a character Taiwan seldom
    /// writes in place of one it writes all the time, which is how 嫋, 淩 and 闇 are kept
    /// out without listing them. Leaving a character as it is, is never refused on those
    /// grounds: that is how the table protects a name.
    static func prefersSystem(
        to written: Character,
        inPhraseOf length: Int, whichOnlyKeeps onlyKeeps: Bool,
        at index: Int, source: [Character], system: [Character],
        isCertainlyOneWord: () -> Bool
    ) -> Bool {
        let offered = system[index]
        if onlyKeeps, length < shortestPhraseThatKeeps, written == "后" || !isCertainlyOneWord() {
            return true
        }
        if written != source[index],
            !ScriptNormalizer.isCommonInTaiwan(written),
            ScriptNormalizer.isCommonInTaiwan(offered)
        {
            return true
        }
        if systemCharacters.contains(where: { $0.system == offered && $0.table == written }) {
            return true
        }
        return systemWords.contains { covers($0, of: offered, at: index, in: system) }
    }

    /// A change that is wrong when the character is all there is between two
    /// punctuation marks. 喂 said to get someone's attention is not 餵, to feed, and what
    /// gets fed cannot be listed.
    static let aloneInAClause: [(from: Character, to: Character)] = [("喂", "餵")]

    /// The changes, among those offered at `positions`, that a guard objects to.
    static func objections(
        source: [Character], offered: [Character], at positions: [Int]
    ) -> Set<Int> {
        var objected: Set<Int> = []
        for index in positions {
            let (from, to) = (source[index], offered[index])
            if aloneInAClause.contains(where: { $0.from == from && $0.to == to }),
                standsAlone(index, in: source)
            {
                objected.insert(index)
                continue
            }
            if let mapping = mappingByChange[Change(from: from, to: to)],
                !mapping.rightIn.contains(where: { covers($0, of: to, at: index, in: offered) })
            {
                objected.insert(index)
                continue
            }
            // A word guard objects where the very character Taiwan keeps was changed.
            for (word, offset) in wordsByOffered[to] ?? []
            where word.taiwan[offset] == from
                && matches(word.offered, in: offered, at: index - offset)
            {
                objected.insert(index)
                break
            }
        }
        return objected
    }

    // MARK: - Lookup

    private struct Change: Hashable {
        let from: Character
        let to: Character
    }

    private static let mappingByChange: [Change: Mapping] = Dictionary(
        uniqueKeysWithValues: mappings.map { (Change(from: $0.from, to: $0.to), $0) })

    /// Each word, under each character ICU wrote in it that Taiwan would not.
    private static let wordsByOffered: [Character: [(word: Word, offset: Int)]] = {
        var index: [Character: [(word: Word, offset: Int)]] = [:]
        for word in words {
            for offset in word.offered.indices where word.offered[offset] != word.taiwan[offset] {
                index[word.offered[offset], default: []].append((word, offset))
            }
        }
        return index
    }()

    /// Whether the character at `index` is a clause by itself, said once or several times.
    private static func standsAlone(_ index: Int, in text: [Character]) -> Bool {
        func ends(_ neighbour: Int) -> Bool {
            guard text.indices.contains(neighbour) else { return true }
            let character = text[neighbour]
            return character.isPunctuation || character.isWhitespace
        }
        var (first, last) = (index, index)
        while first > 0, text[first - 1] == text[index] { first -= 1 }
        while last + 1 < text.count, text[last + 1] == text[index] { last += 1 }
        return ends(first - 1) && ends(last + 1)
    }

    /// Whether `word` occurs in `text` over `index`, with `character` of the word there.
    private static func covers(
        _ word: [Character], of character: Character, at index: Int, in text: [Character]
    ) -> Bool {
        word.indices.contains { offset in
            word[offset] == character && matches(word, in: text, at: index - offset)
        }
    }

    private static func matches(_ word: [Character], in text: [Character], at start: Int) -> Bool {
        guard start >= 0, start + word.count <= text.count else { return false }
        return word.indices.allSatisfy { text[start + $0] == word[$0] }
    }
}
