import Foundation
import MLX
import SayingTypeCore

/// `TranscriptionEngine` backed by Qwen3-ASR, running on the GPU through MLX.
///
/// A different kind of recogniser from Whisper. Whisper is a translator from sound to text
/// that was shown a great deal of subtitled video. This is a language model that was given
/// ears: an audio encoder writes the recording as a sequence of vectors, and a 1.7-billion
/// parameter Qwen3 reads them where a prompt would be and answers with the transcript. Two
/// things follow that matter here. Vocabulary is passed as ordinary text in the system turn
/// and read once with the rest of the prompt, instead of being decoded a token at a time
/// before every sentence. And it punctuates of its own accord.
///
/// This target is the only one allowed to import MLX, as `WhisperKitEngine` is for
/// WhisperKit. The model is implemented here against MLX's array operations, with its
/// tokenizer and its audio features, and nothing else is linked in to run it.
///
/// An actor because MLX arrays are not `Sendable`. The model is created inside it, never
/// leaves it, and every use of it is one of the actor's own methods, so two recordings are
/// never decoded at once.
public actor Qwen3ASREngine: TranscriptionEngine {

    /// What a caller writes to ask for this engine, where a WhisperKit model name would go.
    public static let engineName = "qwen3-asr"

    /// The 1.7B model with the language model's weights stored in eight bits: 2.5 GB.
    public static let defaultModel = "Qwen3-ASR-1.7B-8bit"

    /// Whether a model name given on the command line or chosen in the menu means this
    /// engine: `qwen3-asr` for the default, or `qwen3-asr:` and a variant.
    public static func handles(_ name: String) -> Bool {
        name == engineName || name.hasPrefix(engineName + ":")
    }

    /// Whether a model is on disk, so that a caller can tell a load of a second or two
    /// from a download of gigabytes before starting either.
    public static func isInstalled(
        _ model: String = Qwen3ASREngine.defaultModel, in modelStore: ModelStore = ModelStore()
    ) -> Bool {
        modelStore.installedFolder(
            repository: repository, variant: variant(named: model),
            requiredItems: Qwen3ASRModel.requiredFiles) != nil
    }

    /// The variant a model name refers to: the name itself, or what follows `qwen3-asr:`,
    /// or the default for a bare `qwen3-asr`.
    static func variant(named model: String) -> String {
        if model == engineName { return defaultModel }
        if model.hasPrefix(engineName + ":") {
            return String(model.dropFirst(engineName.count + 1))
        }
        return model
    }

    public enum EngineError: Error, CustomStringConvertible {
        case unknownModel(String)

        public var description: String {
            switch self {
            case .unknownModel(let name):
                """
                \(name) is not on this Mac and is not a model SayingType knows how to \
                download. Put its files in the models folder, or use \(defaultModel)
                """
            }
        }
    }

    public nonisolated let identifier: String
    /// None by default, though for a different reason than Whisper's.
    ///
    /// Vocabulary is cheap here: the model reads it once with the rest of the prompt, and
    /// thirty terms added 0.06 s to a sentence where they added 0.7 s to Whisper's. But on
    /// one real voice, twenty-five sentences, it bought nothing that could be measured.
    /// With none, 16.4% of characters were wrong after correction; with five to a hundred
    /// and fifty terms, 16.8% to 17.4%. That is two to five characters in 506, in both
    /// directions: a place name and a book title heard right, a stammer and a wrong word
    /// elsewhere. And it has a cost that does not show in an error rate. With thirty terms
    /// in the prompt the model was less sure that a one-second phrase was speech at all;
    /// see `Qwen3ASRModel.silenceThreshold`. The dictionary corrects the same terms after
    /// recognition, deterministically. Pass a budget to bring the bias back for vocabulary
    /// no correction can reach.
    public nonisolated let vocabularyTokenBudget: Int
    /// Quick enough to be asked several times a second, and it looks for cancellation
    /// before every token it writes.
    public nonisolated let previewsWhileSpeaking = true
    /// Where models are kept; see `UserLocations.modelsDirectory`.
    public let modelStore: ModelStore
    private let modelName: String
    private var model: Qwen3ASRModel?
    private var preparation: Task<Void, Error>?
    private var currentState: EngineState = .notReady

    /// The account on the hub the MLX conversions are published under.
    static let repository = "mlx-community"

    /// - Parameters:
    ///   - model: a variant name, or the engine name with or without one after a colon.
    ///   - vocabularyTokenBudget: how much dictionary to put in the prompt, in the units
    ///     `ContextEngine` counts in. None by default; see `vocabularyTokenBudget`.
    public init(
        model: String = Qwen3ASREngine.defaultModel,
        vocabularyTokenBudget: Int = 0,
        modelStore: ModelStore = ModelStore()
    ) {
        modelName = Self.variant(named: model)
        identifier = "\(Self.engineName):\(modelName)"
        self.vocabularyTokenBudget = vocabularyTokenBudget
        self.modelStore = modelStore
    }

    public var state: EngineState { currentState }

    public func prepare(progress: @Sendable @escaping (Double) -> Void) async throws {
        guard model == nil else { return }
        // A second caller waits for the first rather than starting a second download.
        if let preparation {
            try await preparation.value
            return
        }
        let task = Task { try await self.load(progress: progress) }
        preparation = task
        defer { preparation = nil }
        do {
            try await task.value
            currentState = .ready
            progress(1)
        } catch {
            currentState = .failed("\(error)")
            throw TranscriptionError.underlying("\(error)")
        }
    }

    /// The shortest recording decoded as it is, in seconds. Anything shorter is lengthened
    /// with silence first; see `AudioPadding`.
    static let minimumSeconds = 1.0

    /// The longest stretch decoded in one go, in seconds.
    ///
    /// A minute, which no dictated sentence approaches; this is for files. The limit is
    /// there because the thing writing the transcript is a language model, and the longer
    /// it writes the more it goes by what it has written and the less by what it hears.
    /// Given two alternating sentences repeated for two and a half minutes, decoded two
    /// minutes at a time, it wrote one of them once more than it was said, at the very end
    /// of a stretch where the audio had already run out. A minute at a time, and thirty
    /// seconds at a time, the count was exact. Shorter stretches also cost less: the same
    /// file took 8.6 s and 7.7 s. Nothing is lost acoustically, since the encoder never
    /// looks further than eight seconds in either direction anyway.
    ///
    /// A longer recording is cut at the quietest moment before the limit; see
    /// `AudioSplitting`.
    static let maximumSeconds = 60.0

    /// How much freed GPU memory MLX may hold on to for reuse, in bytes.
    ///
    /// MLX keeps buffers it has finished with, to save allocating them again, and by
    /// default keeps a great many. Every token written allocates the model's memory of
    /// the conversation anew, one size larger, so over a long recording the discarded
    /// sizes pile up: decoding that two-and-a-half-minute file peaked at 17 GB with the
    /// default and at 4.3 GB with this, at the same speed. For a dictated sentence the
    /// figures were 4.9 GB and 3.6 GB, of which 2.5 GB is the model itself.
    static let reusableMemoryLimit = 128 << 20

    public func transcribe(audio: [Float], context: RecognitionContext) async throws -> Transcript {
        guard let model else { throw TranscriptionError.notPrepared }
        let started = ProcessInfo.processInfo.systemUptime
        let audio = AudioPadding.padded(audio, toAtLeast: Self.minimumSeconds)
        let hints = ContextEngine.promptText(for: context.vocabulary)
        let language = Qwen3Prompt.languageName(for: context.language)

        var segments: [TranscriptSegment] = []
        for range in AudioSplitting.pieces(of: audio, atMost: Self.maximumSeconds) {
            try Task.checkCancellation()
            let seconds = Double(range.count) / AudioFile.sampleRate
            let answer = model.transcribe(
                samples: Array(audio[range]), context: hints, languageName: language,
                tokenLimit: Self.tokenLimit(forSeconds: seconds))
            guard !answer.abandoned else {
                Memory.clearCache()
                throw CancellationError()
            }
            // Nothing is typed for a stretch the model says nobody spoke in, nor for one
            // where it read its own prompt back.
            guard !answer.heardNothing else { continue }
            let text = model.prompt.transcript(from: answer.tokens)
            guard !text.isEmpty, !ContextEngine.isRecital(of: context, text) else { continue }
            segments.append(
                TranscriptSegment(
                    text: text,
                    start: Double(range.lowerBound) / AudioFile.sampleRate,
                    end: Double(range.upperBound) / AudioFile.sampleRate))
        }
        // What the decode allocated is of no use to the next one, and this process may sit
        // idle in the menu bar for hours.
        Memory.clearCache()

        let text = segments.map(\.text).joined(separator: Self.separator(for: context.language))
        guard !text.isEmpty else { throw TranscriptionError.emptyResult }
        return Transcript(
            text: text,
            language: context.language,
            segments: segments,
            duration: ProcessInfo.processInfo.systemUptime - started
        )
    }

    public func transcribe(audioFile: URL, context: RecognitionContext) async throws -> Transcript {
        let samples: [Float]
        do {
            samples = try AudioFile.samples(at: audioFile)
        } catch {
            throw TranscriptionError.underlying("\(error)")
        }
        return try await transcribe(audio: samples, context: context)
    }

    // MARK: - Limits

    /// The most tokens the model may write for a recording of this length.
    ///
    /// Nothing else stops a language model that has started repeating itself, and it would
    /// go on for minutes. Quick speech is six to eight tokens a second, so twenty-four is
    /// room to spare, with a floor for the very short.
    static func tokenLimit(forSeconds seconds: Double) -> Int {
        max(48, Int((seconds * 24).rounded(.up)))
    }

    /// What goes between the transcripts of two stretches of a long recording: nothing in
    /// languages written without spaces, a space otherwise.
    static func separator(for language: String) -> String {
        Transcript.separator(for: language)
    }

    // MARK: - Loading

    private func load(progress: @Sendable @escaping (Double) -> Void) async throws {
        let folder = modelStore.folder(repository: Self.repository, variant: modelName)
        let published = Self.published[modelName].map {
            ModelDownload(source: $0.source, files: $0.files, destination: folder)
        }
        let installed =
            modelStore.installedFolder(
                repository: Self.repository, variant: modelName,
                requiredItems: Qwen3ASRModel.requiredFiles) != nil

        // On disk and whole, by size where the sizes are known: load it without a word to
        // the network. If it then fails to load it is damaged, and the download, which
        // checks every file's content, is what repairs it.
        if installed, published?.isComplete() ?? true {
            currentState = .loading
            progress(0)
            if let loaded = try? Self.loadModel(at: folder) {
                model = loaded
                return
            }
        }
        guard let published else { throw EngineError.unknownModel(modelName) }
        currentState = .downloading(fraction: 0)
        // The last tenth of the bar is loading what was downloaded.
        try await published.run { progress($0 * 0.9) }
        currentState = .loading
        model = try Self.loadModel(at: folder)
    }

    /// Reads the model and runs it once, so that the slow first decode is spent while the
    /// interface says "loading" and not on the first sentence somebody dictates.
    private static func loadModel(at folder: URL) throws -> Qwen3ASRModel {
        Memory.cacheLimit = reusableMemoryLimit
        let model = try Qwen3ASRModel(folder: folder)
        model.warmUp()
        Memory.clearCache()
        return model
    }

    /// A model this engine may download: where from, and exactly which files.
    struct Published {
        let source: URL
        let files: [ModelDownload.File]
    }

    /// The models with a known fingerprint. Anything else has to be on disk already.
    ///
    /// The revision is a commit, not a branch, so what is fetched cannot change underneath
    /// the sizes and hashes listed with it.
    static let published: [String: Published] = [
        defaultModel: Published(
            source: hubFolder(
                model: defaultModel, revision: "a8379a2e2f9e313c9292cdf1af4055ab56d50d55"),
            files: [
                .init(
                    name: "config.json", bytes: 7188,
                    sha256: "1b76b3b6c655fc54595da025f7a96474ad9fa86363303fbdd61a7d8483ccfaf7"),
                .init(
                    name: "tokenizer_config.json", bytes: 12487,
                    sha256: "4942d005604266809309cabc9f4e9cb89ce855d59b14681fdc0e1cc62ea26c4c"),
                .init(
                    name: "vocab.json", bytes: 2_776_833,
                    sha256: "ca10d7e9fb3ed18575dd1e277a2579c16d108e32f27439684afa0e10b1440910"),
                .init(
                    name: "merges.txt", bytes: 1_671_853,
                    sha256: "8831e4f1a044471340f7c0a83d7bd71306a5b867e95fd870f74d0c5308a904d5"),
                .init(
                    name: "model.safetensors", bytes: 2_463_307_541,
                    sha256: "bf304b009cc7eca79283056f787b44c952d24ac22cec787b39732bba3c23c13c"),
            ])
    ]

    private static func hubFolder(model: String, revision: String) -> URL {
        // A constant with no user input in it, so it always parses.
        // swift-format-ignore: NeverForceUnwrap
        URL(string: "https://huggingface.co/\(repository)/\(model)/resolve/\(revision)/")!
    }
}
