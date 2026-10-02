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
