import Foundation
import Testing

@testable import SayingTypeCore

private let ruleDirectory = repositoryRoot.appendingPathComponent("rules")

private func engine(profile: String) throws -> RuleEngine {
    RuleEngine(ruleSet: try RuleLoader.load(profile: profile, in: ruleDirectory))
}

@Suite("Rule loading")
struct RuleLoadingTests {

    @Test("every rule file in the repository loads")
    func filesLoad() throws {
        for profile in ["default", "writing", "coding", "chat"] {
            let set = try RuleLoader.load(profile: profile, in: ruleDirectory)
            #expect(!set.rules.isEmpty, "\(profile) produced no rules")
        }
    }

    @Test("enabled defaults to true and description to empty")
    func defaults() throws {
        let set = try RuleLoader.load(
            yaml: """
                rules:
                  - id: test.one
                    match: { literal: "," }
                    replace: "，"
                """,
            from: URL(fileURLWithPath: "test.yaml")
        )
        #expect(set.rules.count == 1)
        #expect(set.rules[0].enabled)
        #expect(set.rules[0].description.isEmpty)
    }

    @Test("a duplicate rule id in one file is rejected")
    func duplicateIdentifiers() {
        #expect(throws: RuleLoader.LoadError.self) {
            try RuleLoader.load(
                yaml: """
                    rules:
                      - id: same
                        match: { literal: "a" }
                        replace: "b"
                      - id: same
                        match: { literal: "c" }
                        replace: "d"
                    """,
                from: URL(fileURLWithPath: "test.yaml")
            )
        }
    }

    @Test("a profile switches off rules it lists under disable")
    func profileDisables() throws {
        let coding = try RuleLoader.load(profile: "coding", in: ruleDirectory)
        let punctuation = coding.rules.filter { $0.id.hasPrefix("punctuation.") }
        #expect(!punctuation.isEmpty)
        #expect(punctuation.allSatisfy { !$0.enabled }, "coding must keep punctuation half-width")
    }

    @Test("a profile redefines a rule in place rather than appending it")
    func profileRedefinesInPlace() throws {
        let base = RuleSet(rules: [
            Rule(id: "a", match: RulePattern(literal: "1"), replace: "one"),
            Rule(id: "b", match: RulePattern(literal: "2"), replace: "two"),
        ])
        let overlay = RuleSet(rules: [
            Rule(id: "a", match: RulePattern(literal: "1"), replace: "ONE")
        ])
        let merged = base.merged(with: overlay)
        #expect(merged.rules.map(\.id) == ["a", "b"], "order must not depend on redefinition")
        #expect(merged.rules[0].replace == "ONE")
    }
}

@Suite("Rule application")
struct RuleApplicationTests {

    @Test("half-width commas between Chinese characters become full-width")
    func commaWidth() throws {
        let result = try engine(profile: "writing").apply("我覺得卡繆對荒謬的處理,跟異鄉人有點不同")
        #expect(result.rendered == "我覺得卡繆對荒謬的處理，跟異鄉人有點不同")
    }

    @Test("a comma after Latin text but before Chinese also becomes full-width")
    func commaAfterLatin() throws {
        let result = try engine(profile: "writing").apply("我修好了 bug, 然後測試通過了")
        #expect(result.rendered == "我修好了 bug，然後測試通過了")
    }

    @Test("the coding profile leaves punctuation half-width")
    func codingKeepsHalfWidth() throws {
        let input = "我修好了 bug, 然後測試通過了."
        #expect(try engine(profile: "coding").apply(input).rendered == input)
    }

    // MARK: - Spaces between Chinese and English

    @Test(
        "an English word inside Chinese gets a space on each side",
        arguments: [
            ("我在university上課", "我在 university 上課"),
            ("明天的meeting改到下午，記得回email", "明天的 meeting 改到下午，記得回 email"),
            // A name with digits or marks in it is one word.
            ("我用GPT4和C++寫，放在Node.js裡", "我用 GPT4 和 C++ 寫，放在 Node.js 裡"),
            ("用3D列印做一個k8s的模型", "用 3D 列印做一個 k8s 的模型"),
            ("Python3很好用", "Python3 很好用"),
            // Whatever the engine already spaced is left, and nothing is doubled.
            ("我在 university 上課", "我在 university 上課"),
            ("我在 university上課", "我在 university 上課"),
            // A number alone is not a word, and is left as it was heard.
            ("我有3個，第2次，2026年", "我有3個，第2次，2026年"),
            ("版本是3.5沒錯", "版本是3.5沒錯"),
            // Nothing goes next to punctuation.
            ("他說「AI」很強，AI，然後呢", "他說「AI」很強，AI，然後呢"),
            ("我讀《Odyssey》。", "我讀《Odyssey》。"),
            ("English only, no change.", "English only, no change."),
        ])
    func spacing(heard: String, written: String) throws {
        for profile in ["default", "writing", "coding", "chat"] {
            let once = try engine(profile: profile).apply(heard)
            #expect(once.rendered == written, "\(profile)")
            #expect(try engine(profile: profile).apply(once).rendered == written, "\(profile)")
        }
    }

    @Test("a space goes beside a dictionary term, never into it")
    func spacingAroundTerms() throws {
        var text = AnnotatedText(raw: "我用WhisperKit做辨識，穿T恤")
        try text.replace(2..<12, with: "WhisperKit", edit: Edit(layer: .dictionary, category: "ai"))
        // A term with both scripts in it, as a person might list one to keep it whole.
        let shirt = text.rendered.count - 2
        try text.replace(
            shirt..<(shirt + 2), with: "T恤", edit: Edit(layer: .dictionary, category: "things"))
        let result = try engine(profile: "writing").apply(text)
        #expect(result.rendered == "我用 WhisperKit 做辨識，穿 T恤")
        #expect(
            result.segments.contains { $0.text == "WhisperKit" && $0.edit?.layer == .dictionary })
    }

    @Test("rules never touch text the dictionary produced")
    func dictionarySpansAreProtected() throws {
        // A dictionary span containing a half-width comma must survive the punctuation rule,
        // because the dictionary outranks the rule engine.
        var text = AnnotatedText(raw: "看這個a,b")
        try text.replace(
            3..<6, with: "a,b", edit: Edit(layer: .dictionary, category: "programming"))
        let result = try engine(profile: "writing").apply(text)
        // The comma inside it is still half-width. The space is beside the term, not in it.
        #expect(result.rendered == "看這個 a,b")
    }

    @Test("every profile is idempotent on the acceptance sentence")
    func idempotentOnAcceptanceText() throws {
        let input = AnnotatedText(raw: "我昨天讀奧德賽跟鼠疫,我覺得卡繆對荒謬的處理,跟異鄉人有點不同.")
        for profile in ["default", "writing", "coding", "chat"] {
            #expect(try engine(profile: profile).verifyIdempotent(on: input), "\(profile)")
        }
    }

    @Test("Chinese numerals count as Han, not as digits")
    func hanNumeralsAreHan() {
        // 一 and its siblings are Han characters that Swift also reports as numbers. Testing
        // isNumber first would classify them as digits and quietly disable every rule
        // conditioned on Han context next to them.
        for numeral in ["一", "二", "三", "四", "五", "六", "七", "八", "九", "十", "百", "千", "萬"] {
            #expect(ScriptClass.of(Character(numeral)) == .han, "\(numeral)")
        }
        #expect(ScriptClass.of("7") == .digit)
        #expect(ScriptClass.of("a") == .latin)
        #expect(ScriptClass.of(" ") == .space)
        #expect(ScriptClass.of(nil) == .boundary)
        #expect(ScriptClass.of("，") == .punctuation)
    }

    @Test("Han detection covers more than the basic block")
    func hanBeyondTheBasicBlock() {
        // The obvious range U+4E00-U+9FFF misses all of these, and a rule conditioned on
        // Han context would silently stop firing next to them.
        #expect(ScriptClass.of("〇") == .han, "U+3007, ideographic zero")
        #expect(ScriptClass.of("㐀") == .han, "Extension A")
        #expect(ScriptClass.of("𠀀") == .han, "supplementary plane")
        #expect(ScriptClass.of("說") == .han)
        // And it must not swallow neighbouring scripts.
        #expect(ScriptClass.of("ア") == .latin, "katakana is a letter, not Han")
        #expect(ScriptClass.of("한") == .latin, "hangul is a letter, not Han")
    }

    @Test("the comma rule fires before Han outside the basic block too")
    func commaBeforeExtendedHan() throws {
        #expect(try engine(profile: "writing").apply("測試,〇號").rendered == "測試，〇號")
    }

    @Test("a sentence continuing with a Chinese numeral still gets full-width punctuation")
    func punctuationBeforeHanNumeral() throws {
        #expect(try engine(profile: "writing").apply("測試,一下").rendered == "測試，一下")
        #expect(try engine(profile: "writing").apply("有三個,二十個也行").rendered == "有三個，二十個也行")
    }

    @Test("explain names the rule responsible for each change")
    func explanation() throws {
        let steps = try engine(profile: "writing").explain(AnnotatedText(raw: "測試,一下"))
        #expect(steps.contains { $0.rule.id == "punctuation.comma" })
    }

    // MARK: - The conjunction rule, which is the reason rules read spans

    private func annotatedAcceptanceText() throws -> AnnotatedText {
        let dictionary = try DictionaryLoader.load(
            names: ["books", "people", "projects/camus"],
            in: dictionaryDirectory
        )
        return try DictionaryResolver(dictionary: dictionary)
            .resolve("我昨天讀奧德賽跟鼠疫，我覺得卡繆對荒謬的處理跟異鄉人有點不同。")
    }

    @Test("跟 between two titles becomes 和")
    func conjunctionBetweenTitles() throws {
        let result = try engine(profile: "writing").apply(annotatedAcceptanceText())
        #expect(result.rendered.contains("《奧德賽》和《鼠疫》"))
    }

    @Test("跟 joining a verb phrase to a title is left alone")
    func conjunctionAfterVerbPhraseSurvives() throws {
        let result = try engine(profile: "writing").apply(annotatedAcceptanceText())
        #expect(result.rendered.contains("的處理跟《異鄉人》"))
        #expect(!result.rendered.contains("的處理和《異鄉人》"), "a global replacement would break this")
    }

    @Test("the conjunction rule does not fire without the writing profile")
    func conjunctionIsProfileScoped() throws {
        let result = try engine(profile: "chat").apply(annotatedAcceptanceText())
        #expect(result.rendered.contains("《奧德賽》跟《鼠疫》"))
    }

    /// Two tools, which share a category exactly as two titles do.
    private func twoToolsJoinedByGen() throws -> AnnotatedText {
        let dictionary = try DictionaryLoader.load(
            yaml: """
                ai:
                  - canonical: "Ollama"
                    aliases: ["歐拉馬"]
                  - canonical: "ComfyUI"
                    aliases: ["Comfy UI"]
                """,
            from: URL(fileURLWithPath: "ai.yaml")
        )
        return try DictionaryResolver(dictionary: dictionary).resolve("我用歐拉馬跟Comfy UI")
    }

    @Test("跟 between two terms that are not book titles is left alone")
    func conjunctionIsLimitedToBookTitles() throws {
        // The rule used to fire here. With a person's own dictionary of several hundred
        // terms that stopped being the rare case, and in speech 跟 and 和 are the same word.
        let result = try engine(profile: "writing").apply(twoToolsJoinedByGen())
        #expect(result.rendered == "我用 Ollama 跟 ComfyUI")
    }

    @Test("a title next to a term of another category is not a list of titles")
    func conjunctionNeedsATitleOnBothSides() throws {
        let dictionary = try DictionaryLoader.load(
            names: ["books", "people"],
            in: dictionaryDirectory
        )
        let resolved = try DictionaryResolver(dictionary: dictionary).resolve("我把鼠疫跟卡繆放在一起讀")
        let result = try engine(profile: "writing").apply(resolved)
        #expect(result.rendered == "我把《鼠疫》跟卡繆放在一起讀")
    }

    @Test("the same-category condition still works for a rule file that asks for it")
    func sameCategoryConditionStillWorks() throws {
        // No shipped rule uses it now, and the schema only grows, so it keeps its own test.
        let rules = try RuleLoader.load(
            yaml: """
                rules:
                  - id: test.same-category
                    match: { literal: "跟" }
                    replace: "和"
                    when:
                      betweenSameCategorySpans: true
                """,
            from: URL(fileURLWithPath: "test.yaml")
        )
        let result = try RuleEngine(ruleSet: rules).apply(twoToolsJoinedByGen())
        #expect(result.rendered == "我用Ollama和ComfyUI")
    }
}

@Suite("Context engine")
struct ContextEngineTests {

    @Test("the decoder prompt carries spoken forms, not written ones")
    func promptUsesSpokenForms() throws {
        // Sending 《奧德賽》 taught the model to emit brackets, and it chose the wrong pair,
        // which the dictionary then wrapped again. See docs/measurements.md.
        let dictionary = try DictionaryLoader.load(
            names: ["books", "projects/camus"],
            in: dictionaryDirectory
        )
        let context = ContextEngine(dictionary: dictionary).makeContext()
        #expect(context.vocabulary.contains("奧德賽"))
        #expect(!context.vocabulary.contains("《奧德賽》"))
        #expect(context.vocabulary.contains("荒謬"))
        #expect(!context.vocabulary.contains("「荒謬」"))
    }

    @Test("a term with no letters outside its brackets falls back to an alias")
    func spokenFormFallback() {
        let entry = DictionaryEntry(canonical: "「」", aliases: ["空白"], category: "test")
        #expect(entry.spokenForm == "空白")
    }

    @Test("the language code is zh, because zh-TW returns nothing")
    func languageCode() throws {
        let context = ContextEngine(dictionary: TermDictionary()).makeContext()
        #expect(context.language == "zh")
    }

    @Test("the vocabulary is capped to fit the decoder prompt budget")
    func budget() {
        let many = (0..<500).map {
            DictionaryEntry(canonical: "詞\($0)", category: "test")
        }
        let engine = ContextEngine(dictionary: TermDictionary(entries: many))
        #expect(engine.makeContext().vocabulary.count == engine.termLimit)
        #expect(engine.termLimit > 0)
    }

    @Test("the highest-precedence entries are the ones kept")
    func precedenceDecidesWhatFits() {
        // projects/ loads last, so its entries are the ones worth prompt tokens.
        let entries = (0..<40).map { DictionaryEntry(canonical: "詞\($0)", category: "test") }
        let context = ContextEngine(dictionary: TermDictionary(entries: entries)).makeContext()
        #expect(context.vocabulary.first == "詞39")
    }

    @Test("the prompt reads as a list someone might actually write")
    func promptFormatting() {
        let text = ContextEngine.promptText(for: ["Ollama", "WhisperKit", "卡繆"])
        #expect(text == "Ollama、WhisperKit、卡繆")
    }
}
