import Foundation
import Testing

@testable import SayingTypeCore

/// An engine that does nothing, to see what the protocol gives one that does not say.
private struct SilentEngine: TranscriptionEngine {
    let identifier = "silent"
    var state: EngineState { .ready }
    func prepare(progress: @Sendable @escaping (Double) -> Void) async throws {}
    func transcribe(audio: [Float], context: RecognitionContext) async throws -> Transcript {
        Transcript(text: "")
    }
    func transcribe(audioFile: URL, context: RecognitionContext) async throws -> Transcript {
        Transcript(text: "")
    }
}

@Suite("Recognition prompt")
struct RecognitionPromptTests {

    private let terms = [
        DictionaryEntry(canonical: "卡繆", aliases: ["卡謬"], category: "people"),
        DictionaryEntry(canonical: "《鼠疫》", aliases: ["鼠疫"], category: "books"),
    ]

    private var style: String { ContextEngine.styleExample(for: "zh")! }

    // MARK: - How much vocabulary

    @Test("an engine that does not say gets the full budget")
    func defaultBudgetIsFull() {
        #expect(SilentEngine().vocabularyTokenBudget == ContextEngine.tokenBudget)
    }

    @Test("a budget of zero sends no terms at all")
    func zeroBudgetSendsNothing() {
        let engine = ContextEngine(dictionary: TermDictionary(entries: terms), tokenBudget: 0)
        #expect(engine.termLimit == 0)
        #expect(engine.makeContext().vocabulary.isEmpty)
    }

    @Test("any budget above zero still sends one term")
    func smallBudgetSendsOne() {
        let engine = ContextEngine(dictionary: TermDictionary(entries: terms), tokenBudget: 1)
        #expect(engine.termLimit == 1)
        #expect(engine.makeContext().vocabulary.count == 1)
    }

    @Test("a negative budget is no budget")
    func negativeBudgetSendsNothing() {
        let engine = ContextEngine(dictionary: TermDictionary(entries: terms), tokenBudget: -6)
        #expect(engine.makeContext().vocabulary.isEmpty)
    }

    // MARK: - The style example

    @Test("Chinese gets a style example with the punctuation it asks for")
    func chineseHasAStyleExample() throws {
        let example = try #require(ContextEngine.styleExample(for: "zh"))
        #expect(example.contains("，"))
        #expect(example.hasSuffix("。"))
    }

    @Test("a language nobody has worked this out for gets none")
    func otherLanguagesHaveNone() {
        #expect(ContextEngine.styleExample(for: "en") == nil)
        #expect(ContextEngine.styleExample(for: "") == nil)
    }

    @Test("the context carries the style example even when it carries no terms")
    func contextCarriesTheStyle() {
        let context = ContextEngine(dictionary: TermDictionary(), tokenBudget: 0).makeContext()
        #expect(context.vocabulary.isEmpty)
        #expect(context.styleExample == style)
    }

    @Test("a context built by hand has neither, so a caller can send nothing")
    func bareContextIsEmpty() {
        let context = RecognitionContext(language: "zh")
        #expect(context.styleExample == nil)
        #expect(ContextEngine.promptText(for: context).isEmpty)
    }

    // MARK: - The prompt as a whole

    @Test("terms come first and the style example last")
    func promptOrder() {
        let context = ContextEngine(dictionary: TermDictionary(entries: terms)).makeContext()
        let prompt = ContextEngine.promptText(for: context)
        #expect(prompt.hasSuffix(style))
        #expect(prompt.hasPrefix("鼠疫、卡繆。"))
    }

    @Test("with no terms the prompt is the style example alone")
    func promptWithoutTerms() {
        let context = RecognitionContext(styleExample: style)
        #expect(ContextEngine.promptText(for: context) == style)
    }

    @Test("with no style example the prompt is the list of terms, closed with a full stop")
    func promptWithoutStyle() {
        let context = RecognitionContext(vocabulary: ["卡繆", "鼠疫"])
        #expect(ContextEngine.promptText(for: context) == "卡繆、鼠疫。")
    }

    @Test("the prompt sends spoken forms, never the brackets")
    func promptHasNoBrackets() {
        let context = ContextEngine(dictionary: TermDictionary(entries: terms)).makeContext()
        let prompt = ContextEngine.promptText(for: context)
        #expect(!prompt.contains("《"))
        #expect(!prompt.contains("》"))
    }

    // MARK: - A prompt handed back as if it had been said

    private var context: RecognitionContext { RecognitionContext(styleExample: style) }

    @Test("a transcript that is only the style example was not heard")
    func echoAloneIsDropped() {
        #expect(ContextEngine.withoutEcho(of: context, in: style).isEmpty)
    }

    @Test("an echo punctuated or spaced differently is still an echo")
    func echoIsComparedWithoutPunctuation() {
        let variants = [
            "以下是一段繁體中文的口述,包含標點符號",
            " 以下是一段繁體中文的口述 包含標點符號。 ",
            "以下是一段繁體中文的口述，包含標點符號！",
        ]
        for variant in variants {
            #expect(ContextEngine.withoutEcho(of: context, in: variant).isEmpty)
        }
    }

    @Test("what follows an echo is kept")
    func speechAfterAnEchoSurvives() {
        let heard = style + "我今天要去開會。"
        #expect(ContextEngine.withoutEcho(of: context, in: heard) == "我今天要去開會。")
    }

    @Test("ordinary speech is returned exactly as it came")
    func ordinarySpeechIsUntouched() {
        for heard in ["我今天要去開會。", "以下是我的想法。", "", "  前後有空白  "] {
            #expect(ContextEngine.withoutEcho(of: context, in: heard) == heard)
        }
    }

    @Test("a sentence that only starts like the example is speech, not an echo")
    func partialMatchIsNotAnEcho() {
        let heard = "以下是一段繁體中文的口述，包含很多內容。"
        #expect(ContextEngine.withoutEcho(of: context, in: heard) == heard)
        let shorter = "以下是一段繁體中文"
        #expect(ContextEngine.withoutEcho(of: context, in: shorter) == shorter)
    }

    @Test("the example in the middle of a sentence was spoken, so it stays")
    func echoIsOnlyRemovedFromTheFront() {
        let heard = "他說：" + style
        #expect(ContextEngine.withoutEcho(of: context, in: heard) == heard)
    }

    @Test("with no style example there is nothing to echo")
    func noStyleNoChange() {
        let bare = RecognitionContext(language: "zh")
        #expect(ContextEngine.withoutEcho(of: bare, in: style) == style)
    }
}
