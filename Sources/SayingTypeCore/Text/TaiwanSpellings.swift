/// What Taiwan writes that neither source of spellings offers.
///
/// `ConversionGuards` can stop a change and cannot make one. Three things need one made.
/// All are for Simplified text; what is already Traditional is not looked at.
enum TaiwanSpellings {

    // MARK: - Forms

    /// A form of a character the system writes, and the form of the same character Taiwan
    /// writes. 开启 came out 開啓 in every sentence it was said in.
    ///
    /// Of the 6,763 characters of GB 2312, the system gives 580 one that is outside the
    /// 5,401 Taiwan uses most. Nearly all are simply rare. These have a common form.
    static let forms: [Character: Character] = [
        "啓": "啟", "竪": "豎", "鈎": "鉤", "鉢": "缽", "醖": "醞", "贋": "贗", "鰐": "鱷",
        "鮎": "鯰", "繮": "韁", "壠": "壟", "飈": "飆", "灧": "灩", "齶": "顎", "縧": "絛",
        "鷀": "鶿",
    ]

    // MARK: - Words

    /// Words said every day in Taiwan that the table does not have, or that another phrase
    /// takes a character from.
    ///
    /// One is believed only where it is made of whole words, so that 很准 is not found in
    /// 很准时 or 很困 in 很困难. It is then believed over everything else, guards included.
    /// Before adding one, think of the sentence where those characters mean something else
    /// and the words still end there: 困了 is not here because of 这件事困了我很久, nor is
    /// 说不准, because he may be saying that it is not allowed.
    static let words = PhraseTable([
        // 不准 is left as it is heard, by a guard that cannot see what comes after it.
        "准确": "準確", "准时": "準時", "准备": "準備", "准不准": "準不準",
        "很准": "很準", "好准": "好準", "太准": "太準", "真准": "真準", "超准": "超準",
        "更准": "更準", "最准": "最準", "挺准": "挺準", "蛮准": "蠻準", "够准": "夠準",
        "得准": "得準", "那么准": "那麼準", "这么准": "這麼準",
        // Sleepy. 困 by itself is as often to be stuck.
        "很困": "很睏", "好困": "好睏", "太困": "太睏", "真困": "真睏", "超困": "超睏",
        "有点困": "有點睏", "那么困": "那麼睏", "这么困": "這麼睏",
        // Water. The system writes 衝, to rush, for every 冲 it has no word for.
        "冲个澡": "沖個澡", "冲一杯": "沖一杯", "冲两杯": "沖兩杯", "冲杯": "沖杯",
        "冲了一杯": "沖了一杯", "冲了两杯": "沖了兩杯", "冲一壶": "沖一壺",
        "冲了一壶": "沖了一壺", "冲咖啡": "沖咖啡", "冲牛奶": "沖牛奶", "冲奶粉": "沖奶粉",
        "冲冷水": "沖冷水", "冲热水": "沖熱水", "冲马桶": "沖馬桶", "冲干净": "沖乾淨",
        "用水冲": "用水沖",
        // 回覆 is to answer, which is what is mostly meant.
        "回复正常": "回復正常", "回复原状": "回復原狀", "回复原来": "回復原來",
        "回复原本": "回復原本", "回复平静": "回復平靜", "回复体力": "回復體力", "回复成": "回復成",
        "系安全带": "繫安全帶", "系上安全带": "繫上安全帶",
        "周内": "週內", "回转寿司": "迴轉壽司", "面线": "麵線", "卡里": "卡裡",
        // What a bank does. The table's 髮卡 is a hairpin, and that is 髮夾 here.
        "发卡": "發卡",
        "长卷发": "長捲髮",
        // Said of people, and written 後 by the system, which knows 皇后 and 王后. In the
        // second it finds a heel, 后跟.
        "影后": "影后", "王后跟": "王后跟",
    ])

    // MARK: - 里

    /// Whether the 里 at `index`, which nothing has changed, says that something is inside
    /// something: 公司里, 包包里, 函数里.
    ///
    /// The system has 裡 for the commonest forty or so (家里, 房间里) and leaves the rest.
    /// The table was written for a program that takes every 里 for this one unless a
    /// phrase says otherwise, and so 860 of its phrases are there to say otherwise:
    /// distances, neighbourhoods and names. But no list has every name, and 伊里亚德 and
    /// 帕里斯 are in none. So it has to come after something that has an inside: a word of
    /// two characters or more, or one of `holders`. Anything else is left as it is heard.
    static func isInside(
        at index: Int, of source: [Character], words: WordDivision,
        keptBy readings: [PhraseTable.Reading]
    ) -> Bool {
        let isAlone = words.isWhole(from: index, length: 1)
        guard isAlone || words.isOneWord(from: index - 1, length: 2),
            let last = source[..<index].lastIndex(where: { !$0.isWhitespace }),
            !names.contains(where: { source[index...].starts(with: $0) })
        else { return false }

        let before = source[last]
        if numbers.contains(before) { return false }
        let isWordOfOne = !isAlone || words.isOneWord(from: last, length: 1)
        guard
            closing.contains(before) || (before.isASCII && before.isLetter)
                || (isWordOfOne ? holders.contains(before) : before.isLetter)
        else { return false }

        return !readings.contains { reading in
            guard reading.written == source[index],
                words.isWhole(from: reading.start, length: reading.length)
            else { return false }
            // 里查 and 里加 are names, and are found in 系统里查不到 and 群组里加人. One
            // that begins with 里 is a name when it is a word.
            return reading.start != index
                || words.isOneWord(from: reading.start, length: reading.length)
        }
    }

    /// What begins with this 里 and is not inside anything: the smallest part of a town,
    /// which has a head and a meeting, and money.
    private static let names = ["里民", "里长", "里干事", "里办公处", "里亚尔"].map(Array.init)

    /// Ten 里 is a distance, and 这个里 is a neighbourhood.
    private static let numbers = Set<Character>("零〇一二三四五六七八九十百千万亿两几半个0123456789")

    /// Words of one character that a thing can be inside of, and the last characters of
    /// words the lexicon does not have because they are Taiwan's: 欄位, 軟體, 螢幕, 便當.
    /// One that is missing costs a 里 left as it was heard. One that names are spelled with
    /// would cost the name.
    private static let holders = Set<Character>(
        """
        书歌梦水眼嘴口手心店山村城车杯碗锅袋盒箱柜群图剧班组院局队网库年月周季夜天句页表档包夹\
        桶缸洞河湖池海林园房屋楼家厂校镇县国词字话信文诗戏片会课册框窗门墙床被衣鞋帽头脑肚胃\
        血骨肉汤菜饭粥茶酒雨雪风雾火土泥沙草井沟田庙寺船舱瓶罐壶盆盘篮笼圈堆族党帮稿篇段章节\
        栏区块层码域类单账帐坑窝棚馆室厅街巷站场市位体碟幕讯息运当格器簿历匣集辑专团梯罩
        """)

    private static let closing = Set<Character>("」』》〉）】”’)]")
}
