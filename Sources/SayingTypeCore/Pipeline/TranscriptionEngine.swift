import Foundation

/// What the Context Engine knows before recognition starts.
///
/// The vocabulary is not a hint. Measured on this project's fixtures, feeding dictionary
/// terms to the decoder recovered every proper-noun error that the same model got wrong
/// without them, including ones no post-hoc correction could have fixed. It costs about
/// 0.08 s. See `docs/measurements.md`.
public struct RecognitionContext: Sendable, Hashable {
    /// Canonical forms to bias the decoder toward, already trimmed to the prompt budget.
    public var vocabulary: [String]
    /// Whisper language code. Note that `zh-TW` produces empty output and `zh` is correct;
    /// Traditional Chinese is achieved by the script normaliser, not by this field.
    public var language: String
    /// Which rules profile the text pipeline will use afterwards.
    public var profile: String
    /// Bundle identifier of the frontmost application, for per-app vocabulary later.
    public var appBundleID: String?

    public init(
        vocabulary: [String] = [],
        language: String = "zh",
        profile: String = "writing",
        appBundleID: String? = nil
    ) {
        self.vocabulary = vocabulary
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
/// Deliberately narrow. Audio in, text out, plus the vocabulary bias, because that is the
/// one input measurement showed to matter more than anything else available here.
public protocol TranscriptionEngine: Sendable {
    /// Shown in the interface and recorded in logs.
    var identifier: String { get }

    var state: EngineState { get async }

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

    public var termLimit: Int { max(1, tokenBudget / Self.tokensPerTerm) }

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
}
