import Foundation

/// What the Context Engine knows before recognition starts.
///
/// Two measurements pull in different directions here, and both are true. On this project's
/// synthesised fixtures, with a small model and a handful of terms, feeding dictionary terms
/// to the decoder recovered every proper-noun error the same model made without them, for
/// about 0.08 s. On a real voice, with a large model and a personal dictionary that fills
/// the budget, thirty terms cost 0.7 s a sentence and changed the error rate by less than
/// twenty-five sentences can resolve. So how much vocabulary to send is the engine's call,
/// not a constant: see `TranscriptionEngine.vocabularyTokenBudget` and
/// `docs/measurements.md` section 24.
public struct RecognitionContext: Sendable, Hashable {
    /// Canonical forms to bias the decoder toward, already trimmed to the prompt budget.
    public var vocabulary: [String]
    /// A sentence written the way the output should look, for engines that imitate what
    /// precedes the audio. See `ContextEngine.styleExample(for:)`.
    public var styleExample: String?
    /// Whisper language code. Note that `zh-TW` produces empty output and `zh` is correct;
    /// Traditional Chinese is achieved by the script normaliser, not by this field.
    public var language: String
    /// Which rules profile the text pipeline will use afterwards.
    public var profile: String
    /// Bundle identifier of the frontmost application, for per-app vocabulary later.
    public var appBundleID: String?

    public init(
        vocabulary: [String] = [],
        styleExample: String? = nil,
        language: String = "zh",
        profile: String = "writing",
        appBundleID: String? = nil
    ) {
        self.vocabulary = vocabulary
        self.styleExample = styleExample
        self.language = language
        self.profile = profile
        self.appBundleID = appBundleID
    }
}

public struct TranscriptSegment: Sendable, Hashable {
    public var text: String
    public var start: Double
    public var end: Double

    public init(text: String, start: Double, end: Double) {
        self.text = text
        self.start = start
        self.end = end
    }
}

public struct Transcript: Sendable, Hashable {
    public var text: String
    public var language: String
    public var segments: [TranscriptSegment]
    /// Wall-clock seconds the engine took, for the latency budget.
    public var duration: Double

    public init(
        text: String,
        language: String = "zh",
        segments: [TranscriptSegment] = [],
        duration: Double = 0
    ) {
        self.text = text
        self.language = language
        self.segments = segments
        self.duration = duration
    }
}

extension Transcript {
    /// What goes between two pieces of text recognised separately: nothing in languages
    /// written without spaces, a space otherwise.
    public static func separator(for language: String) -> String {
        let primary = language.lowercased().split(whereSeparator: { $0 == "-" || $0 == "_" }).first
        return ["zh", "yue", "ja", "th"].contains(primary.map(String.init) ?? "") ? "" : " "
    }
}

public enum EngineState: Sendable, Hashable {
    case notReady
    case downloading(fraction: Double)
    case loading
    case ready
    case failed(String)
}

/// The seam that lets WhisperKit be replaced later by whisper.cpp, Qwen3-ASR or a cloud
/// engine without anything upstream noticing.
///
/// Deliberately narrow. Audio in, text out, plus a context saying what to expect and how
/// the output should look. On synthesised fixtures that context mattered more than anything
/// else available here; `RecognitionContext` says where it stops paying.
public protocol TranscriptionEngine: Sendable {
    /// Shown in the interface and recorded in logs.
    var identifier: String { get }

    var state: EngineState { get async }

    /// How many decoder tokens of vocabulary this engine should be sent.
    ///
    /// The engine's to say, because the price differs by an order of magnitude between
    /// engines. One that takes a list of strings to listen for pays nothing for a long list.
    /// A Whisper decoder reads its prompt one token at a time, before the first word of the
    /// answer, on every sentence. Zero means send none.
    var vocabularyTokenBudget: Int { get }

    /// Whether this engine may be asked for the text so far while the person is still
    /// speaking; see `LivePreview`.
    ///
    /// Two things have to be true, and both are the engine's to know. It answers in a
    /// fraction of the time the sound took to say, since it is asked several times a
    /// second. And it gives up an attempt promptly when its task is cancelled, because the
    /// moment the key is released the attempt in hand is worthless and the real one is
    /// waiting behind it.
    var previewsWhileSpeaking: Bool { get }

    /// Downloads and loads whatever the engine needs.
    ///
    /// Separate from initialisation because it is slow enough to need a progress indicator:
    /// a large model took 139 seconds on first load on an M-series Mac, most of it Core ML
    /// specialising the model for the Neural Engine, during which silence reads as a hang.
    func prepare(progress: @Sendable @escaping (Double) -> Void) async throws

    /// 16 kHz mono float samples in, transcript out.
    func transcribe(audio: [Float], context: RecognitionContext) async throws -> Transcript

    /// Convenience for a file on disk, for the CLI and for fixtures.
    func transcribe(audioFile: URL, context: RecognitionContext) async throws -> Transcript
}

extension TranscriptionEngine {
    /// A full budget, for engines that do not pay per term.
    public var vocabularyTokenBudget: Int { ContextEngine.tokenBudget }

    /// Not unless the engine says so.
    public var previewsWhileSpeaking: Bool { false }
}

public enum TranscriptionError: Error, CustomStringConvertible {
    case notPrepared
    case emptyResult
    case underlying(String)

    public var description: String {
        switch self {
        case .notPrepared: "the transcription engine has not finished loading"
        case .emptyResult: "the engine returned no text"
        case .underlying(let detail): detail
        }
    }
}

/// Chooses which dictionary terms are worth spending decoder prompt tokens on.
///
/// The prompt is bounded, so a dictionary of any size cannot simply be poured into it. That
/// constraint is what turns per-app and per-project vocabulary from a nicety into a real
/// feature: something has to decide what matters right now.
///
/// While everything fits, everything goes in, highest precedence first: `projects/` before
/// the topic files and those before `global.yaml`, as the load order intends. Once it does
/// not fit, the terms recognition is known to get wrong go first, most often misheard at the
/// top. An alias is a record of exactly that: somebody said the term and something else was
/// written. A term with no aliases has never been seen to fail, so it is the one to leave
/// out. A personal dictionary of several hundred names made this necessary; by precedence
/// alone the prompt would hold whichever thirty happened to be listed last.
public struct ContextEngine: Sendable {
    /// Roughly how many decoder tokens one term costs. Measured at 37 tokens for seven
    /// mixed Chinese and Latin terms plus separators.
    public static let tokensPerTerm = 6
    /// Conservative share of Whisper's prompt window.
    public static let tokenBudget = 180

    public let dictionary: TermDictionary
    public let language: String
    /// How many decoder tokens the vocabulary prompt may occupy.
    public let tokenBudget: Int

    public init(
        dictionary: TermDictionary,
        language: String = "zh",
        tokenBudget: Int = ContextEngine.tokenBudget
    ) {
        self.dictionary = dictionary
        self.language = language
        self.tokenBudget = tokenBudget
    }

    /// How many terms fit. Zero when the budget is zero, which is how an engine that finds
    /// vocabulary too expensive asks for none; any smaller positive budget still sends one.
    public var termLimit: Int {
        tokenBudget <= 0 ? 0 : max(1, tokenBudget / Self.tokensPerTerm)
    }

    public func makeContext(
        profile: String = "writing",
        appBundleID: String? = nil
    ) -> RecognitionContext {
        // The spoken form, not the canonical one: the prompt models what the user will say,
        // and people do not pronounce 《》 or 「」. See DictionaryEntry.spokenForm.
        var seen = Set<String>()
        let candidates = dictionary.entries
            .reversed()
            .filter { seen.insert($0.spokenForm).inserted }
        let chosen: [String]
        if candidates.count <= termLimit {
            chosen = candidates.map(\.spokenForm)
        } else {
            chosen = candidates.enumerated()
                .sorted { left, right in
                    let leftCount = Self.timesMisheard(left.element)
                    let rightCount = Self.timesMisheard(right.element)
                    // The position breaks ties, which keeps precedence order among equals
                    // and makes the choice the same on every run.
                    return leftCount != rightCount
                        ? leftCount > rightCount : left.offset < right.offset
                }
                .prefix(termLimit)
                .map(\.element.spokenForm)
        }
        return RecognitionContext(
            vocabulary: chosen,
            styleExample: Self.styleExample(for: language),
            language: language,
            profile: profile,
            appBundleID: appBundleID
        )
    }

    /// How many distinct wrong forms are on record for a term.
    ///
    /// The spoken form does not count. `奧德賽` is an alias of `《奧德賽》` because that is
    /// how the title is said, not because recognition got it wrong.
    static func timesMisheard(_ entry: DictionaryEntry) -> Int {
        Set(entry.aliases).subtracting([entry.canonical, entry.spokenForm]).count
    }

    /// The prompt string handed to the engine. Separated by the Chinese enumeration comma,
    /// which is how such a list would actually be written, so it sits naturally in the
    /// model's prior rather than looking like markup.
    public static func promptText(for vocabulary: [String]) -> String {
        vocabulary.joined(separator: "、")
    }

    /// A sentence written the way dictated text should come out, or nil for a language this
    /// has not been worked out for.
    ///
    /// Whisper continues from its prompt in the prompt's own style. Given nothing, the large
    /// model wrote a real voice's sentences with no punctuation at all. Given this one
    /// sentence it put 。 at the end and commas at the pauses, for about 0.2 s a sentence.
    /// Punctuation is not something a later layer can restore: where a speaker paused is in
    /// the audio, not in the text.
    ///
    /// It says what it is rather than being a sample of somebody's conversation, because
    /// whatever a prompt says is also what Whisper is most likely to invent over silence. An
    /// engine that sends this must drop a transcript that merely repeats it; see
    /// `withoutEcho(of:in:)`.
    public static func styleExample(for language: String) -> String? {
        language == "zh" ? "以下是一段繁體中文的口述，包含標點符號。" : nil
    }

    /// The whole prompt for an engine that imitates what precedes the audio: the vocabulary
    /// first, then the style example, so that the last thing before the answer is a finished
    /// sentence rather than a list.
    public static func promptText(for context: RecognitionContext) -> String {
        var parts: [String] = []
        if !context.vocabulary.isEmpty {
            parts.append(promptText(for: context.vocabulary) + "。")
        }
        if let style = context.styleExample, !style.isEmpty { parts.append(style) }
        return parts.joined()
    }

    /// Whether a transcript is the vocabulary being read back and not something said.
    ///
    /// A recogniser built on a language model can, given a recording with nothing in it
    /// that it understands, answer with the nearest text to hand, and the vocabulary is
    /// sitting in its prompt. One did exactly that over three seconds of silence: thirty
    /// dictionary terms, in order, with full confidence. For a tool that types what it
    /// hears into whatever has focus, that is the worst thing it could type.
    ///
    /// The test is narrow on purpose, because the alternative failure is throwing away
    /// real speech. The transcript has to open with the first three terms in the order
    /// the prompt listed them. That order is the Context Engine's ranking, which nobody
    /// speaks in by chance. Fewer than three terms and nothing is ever called a recital.
    public static func isRecital(of context: RecognitionContext, _ text: String) -> Bool {
        guard context.vocabulary.count >= 3 else { return false }
        let opening = CharacterErrorRate.normalise(context.vocabulary.prefix(3).joined())
        guard !opening.isEmpty else { return false }
        return CharacterErrorRate.normalise(text).starts(with: opening)
    }

    /// Removes the style example from the front of a transcript that repeats it.
    ///
    /// Over silence or noise a Whisper model can return its own prompt as if it had been
    /// said. Nobody dictates this sentence, so a transcript that is it, or begins with it,
    /// was not heard. Only the leading position is checked: that is where an echo appears,
    /// and anywhere else the words would have to have been spoken. Punctuation, spacing and
    /// case are ignored in the comparison, since an echo is rarely letter-perfect there.
    public static func withoutEcho(of context: RecognitionContext, in text: String) -> String {
        guard let style = context.styleExample else { return text }
        let echoed = CharacterErrorRate.normalise(style)
        guard !echoed.isEmpty else { return text }
        var remaining = Substring(text)
        var matched = 0
        while matched < echoed.count, let character = remaining.first {
            remaining = remaining.dropFirst()
            let folded = CharacterErrorRate.normalise(String(character))
            if folded.isEmpty { continue }
            guard folded.count == 1, folded[0] == echoed[matched] else { return text }
            matched += 1
        }
        guard matched == echoed.count else { return text }
        return String(remaining.drop { !($0.isLetter || $0.isNumber) })
    }
}
