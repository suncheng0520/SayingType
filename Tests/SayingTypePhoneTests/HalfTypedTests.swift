import Testing

@testable import SayingTypePhone

@Suite("A word still being chosen on a Zhuyin keyboard")
struct HalfTypedTests {

    @Test(
        "sounds that have no character yet are not a word",
        arguments: [
            "ㄠˋ", "ㄉㄜˊ", "ㄙㄞˋ", "ㄇㄚ˙", "ㄏㄠˇ", "ㄊㄚ", "ㄅ", "ㄦ",
            // A character already chosen, and the next one on its way.
            "奧ㄉㄜˊ", "《奧德ㄙㄞˋ", "Whisperㄎ",
            // A tone alone, which is what is left when its letters are deleted first.
            "奧ˋ", "ˇ", "ˉ", "ˊ", "˙",
        ])
    func sounds(_ text: String) {
        #expect(HalfTyped.holdsSounds(text))
    }

    @Test(
        "a word is a word, in whatever script, with whatever marks",
        arguments: [
            "", " ", "奧德賽", "《奧德賽》", "「荒謬」", "卡繆", "WhisperKit", "Whisper Kit",
            "三號機", "T 恤", "2026", "，。、；：？！……", "（）—·",
            // Pinyin with its tones is letters with accents, not these marks.
            "ào dé sài", "lǜ", "nǚ",
            // What stands beside the two blocks, and is not in them.
            "かな", "カナ", "ヿ", "ㄱ", "㆐", "㇀", "ㇰ",
            // Marks that look like the tones and are not.
            "'", "`", "´", "ˆ", "˜",
        ])
    func words(_ text: String) {
        #expect(!HalfTyped.holdsSounds(text))
    }

    @Test("the two blocks are taken whole, and nothing on either side of them")
    func theBlocks() {
        func holds(_ value: UInt32) -> Bool {
            HalfTyped.holdsSounds(String(Character(Unicode.Scalar(value)!)))
        }
        #expect(!holds(0x30FF))
        #expect(holds(0x3105))
        #expect(holds(0x312F))
        #expect(!holds(0x3130))
        #expect(!holds(0x319F))
        #expect(holds(0x31A0))
        #expect(holds(0x31BF))
        #expect(!holds(0x31C0))
    }

    @Test("a word written in these letters on purpose is refused too, and that is known")
    func writtenSoOnPurpose() {
        #expect(HalfTyped.holdsSounds("好ㄉ"))
        #expect(HalfTyped.holdsSounds("ㄅㄆㄇ"))
    }
}
