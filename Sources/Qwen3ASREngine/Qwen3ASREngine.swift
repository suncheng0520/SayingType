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
        /// The model is not in the models folder, or not all of it, and this engine was
        /// made not to fetch one.
        case notInstalled(String)

        public var description: String {
            switch self {
            case .unknownModel(let name):
                """
                \(name) is not on this Mac and is not a model SayingType knows how to \
                download. Put its files in the models folder, or use \(defaultModel)
                """
            case .notInstalled(let name):
                "\(name) is not in the models folder, or not all of it, and nothing is fetched here"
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
    /// The longest stretch decoded in one go, in seconds; see `maximumSeconds`.
    public nonisolated let longestPiece: Double
    /// Whether `prepare` may fetch a model that is missing or damaged.
    public nonisolated let mayDownload: Bool
    private let modelName: String
    private var model: Qwen3ASRModel?
    private var preparation: Task<Void, Error>?
    private var currentState: EngineState = .notReady
    /// How many times the model has been let go, so that a preparation that was waiting
    /// for a download when it happened does not put a model back.
    private var lettingsGo = 0

    /// The account on the hub the MLX conversions are published under.
    static let repository = "mlx-community"

    /// - Parameters:
    ///   - model: a variant name, or the engine name with or without one after a colon.
    ///   - vocabularyTokenBudget: how much dictionary to put in the prompt, in the units
    ///     `ContextEngine` counts in. None by default; see `vocabularyTokenBudget`.
    ///   - longestPiece: the longest stretch decoded in one go, in seconds: a minute
    ///     unless given, never more, and never under `shortestLimit`. The memory a decode
    ///     takes follows its longest piece and not the recording, so a device with less
    ///     of it asks for shorter pieces.
    ///   - mayDownload: whether `prepare` may fetch the model. Where it may not, what is
    ///     in the models folder is loaded or `prepare` throws, and nothing is asked of
    ///     the network for any model, one this engine knows how to fetch included.
    public init(
        model: String = Qwen3ASREngine.defaultModel,
        vocabularyTokenBudget: Int = 0,
        modelStore: ModelStore = ModelStore(),
        longestPiece: Double = Qwen3ASREngine.maximumSeconds,
        mayDownload: Bool = true
    ) {
        modelName = Self.variant(named: model)
        identifier = "\(Self.engineName):\(modelName)"
        self.vocabularyTokenBudget = vocabularyTokenBudget
        self.modelStore = modelStore
        self.longestPiece = Self.held(longestPiece)
        self.mayDownload = mayDownload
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
            // Let go again while this waited to be told: then it is not ready.
            guard model != nil else {
                currentState = .notReady
                throw CancellationError()
            }
            currentState = .ready
            progress(1)
        } catch is CancellationError {
            currentState = .notReady
            throw CancellationError()
        } catch {
            currentState = .failed(Self.words(for: error))
            throw TranscriptionError.underlying(Self.words(for: error))
        }
    }

    /// Lets the model go: its weights, and what MLX kept for reuse beside them, go back to
    /// the system. `prepare` loads it again, which takes as long as the first load of a
    /// model that is on disk.
    ///
    /// For a device where a gigabyte held by an app nobody is speaking to is what gets the
    /// app ended. The Mac's app never calls it.
    ///
    /// Not to be called in the middle of a sentence, and it cannot be: a decode is one of
    /// this actor's own methods and has no place where another can come in, so this runs
    /// before a sentence or after it. The same is true of a load from disk. A preparation
    /// that is waiting for a download is not stopped, and does not put a model back.
    public func release() {
        lettingsGo += 1
        model = nil
        switch currentState {
        case .downloading: break
        default: currentState = .notReady
        }
        Memory.clearCache()
    }

    /// For tests; see `Qwen3ASRModel.spoiling`.
    func spoil(_ spoiling: (@Sendable (Qwen3ASRModel.Compute, MLXArray) -> MLXArray)?) {
        model?.spoiling = spoiling
    }

    /// An error as a sentence: what MLX said, and not the name of the case it came in.
    ///
    /// MLX ends everything it says with where its own source was on the machine that built
    /// the program. That is of no use to whoever is shown it, and on a build made on
    /// somebody's own machine it is a path under their home folder. It is left off.
    static func words(for error: any Error) -> String {
        let words = (error as? LocalizedError)?.errorDescription ?? "\(error)"
        guard error is MLXError, let place = words.range(of: " at /", options: .backwards)
        else { return words }
        return String(words[..<place.lowerBound])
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
    public static let maximumSeconds = 60.0

    /// The least `longestPiece` may be, in seconds. The quiet moment to cut at is looked
    /// for in the last five seconds of a piece, and never in more than half of it.
    static let shortestLimit = 10.0

    /// A limit somebody asked for, held to what the engine will do. What is not a number
    /// is a minute.
    static func held(_ longestPiece: Double) -> Double {
        longestPiece.isNaN
            ? maximumSeconds : min(max(longestPiece, shortestLimit), maximumSeconds)
    }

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
        for range in pieces(of: audio) {
            try Task.checkCancellation()
            let seconds = Double(range.count) / AudioFile.sampleRate
            let answer: Qwen3ASRModel.Answer
            do {
                answer = try model.transcribe(
                    samples: Array(audio[range]), context: hints, languageName: language,
                    tokenLimit: Self.tokenLimit(forSeconds: seconds))
            } catch {
                // MLX could not compute. Nothing of this sentence is of use, the model is
                // as it was, and what the attempt allocated goes back.
                Memory.clearCache()
                throw TranscriptionError.underlying(Self.words(for: error))
            }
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

    /// The stretches a recording is decoded in, each `longestPiece` at the most.
    nonisolated func pieces(of audio: [Float]) -> [Range<Int>] {
        AudioSplitting.pieces(of: audio, atMost: longestPiece)
    }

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
        var failure: (any Error)?
        if installed, published?.isComplete() ?? true {
            currentState = .loading
            progress(0)
            do {
                model = try Self.loadModel(at: folder)
                return
            } catch {
                // Kept: where nothing can be fetched to repair it, this is what went
                // wrong, and "not a model that can be downloaded" is not.
                failure = error
            }
        }
        guard mayDownload else { throw failure ?? EngineError.notInstalled(modelName) }
        guard let published else { throw failure ?? EngineError.unknownModel(modelName) }
        let lettingsGo = lettingsGo
        currentState = .downloading(fraction: 0)
        // The last tenth of the bar is loading what was downloaded.
        try await published.run { progress($0 * 0.9) }
        // Let go while it was arriving: the files are kept, the model is not loaded.
        guard lettingsGo == self.lettingsGo else { throw CancellationError() }
        currentState = .loading
        model = try Self.loadModel(at: folder)
    }

    /// Reads the model and runs it once, so that the slow first decode is spent while the
    /// interface says "loading" and not on the first sentence somebody dictates.
    private static func loadModel(at folder: URL) throws -> Qwen3ASRModel {
        Memory.cacheLimit = reusableMemoryLimit
        do {
            let model = try Qwen3ASRModel(folder: folder)
            try model.warmUp()
            Memory.clearCache()
            return model
        } catch {
            // The model that would not run is gone by here, and what it held goes back
            // before anything else is tried.
            Memory.clearCache()
            throw error
        }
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
            ]),
        // The smaller model, which is the one a phone can hold. It is in no list and is
        // nobody's default: on a Mac it is used only by whoever names it, and the phone
        // app is made never to fetch. It is here so that its files can be held to these
        // sizes and fingerprints wherever they came from: one cut short is never loaded.
        // `docs/measurements.md` section 61; `Scripts/phone-model.sh` has the same rows.
        phoneModel: Published(
            source: hubFolder(
                model: phoneModel, revision: "89e96d92ba34aca20b3e29fb10cc284097d1219f"),
            files: [
                .init(
                    name: "config.json", bytes: 7187,
                    sha256: "5d104a945fed08728ab010f12bf3ce5ab4d0794bba276d81bff5bd83ae9d2be0"),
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
                    name: "model.safetensors", bytes: 1_006_229_426,
                    sha256: "b5bfe4abc1b4c6e58b633096682ec2b6297298add1527119936107d211adf0e8"),
            ]),
    ]

    private static func hubFolder(model: String, revision: String) -> URL {
        // A constant with no user input in it, so it always parses.
        // swift-format-ignore: NeverForceUnwrap
        URL(string: "https://huggingface.co/\(repository)/\(model)/resolve/\(revision)/")!
    }
}

// MARK: - On a phone

extension Qwen3ASREngine {

    /// The model a phone can hold: Qwen3-ASR's smaller one at 8 bits, a gigabyte on disk
    /// and in memory, and the one that was measured there (`docs/measurements.md`
    /// sections 62 and 63).
    public static let phoneModel = "Qwen3-ASR-0.6B-8bit"

    /// The longest stretch decoded in one go on a phone, in seconds. A minute in one
    /// piece took 566 MB more than two halves and was no quicker (section 63).
    public static let phoneLongestPiece = 30.0

    /// The engine as the phone app makes it, and the only way it does: the smaller
    /// model, pieces of thirty seconds, and **nothing fetched**. What is in the models
    /// folder is loaded if it is whole by size, or `prepare` throws; a file that is
    /// missing or short is not asked of the network and is not handed to MLX.
    public static func forThePhone(modelStore: ModelStore = ModelStore()) -> Qwen3ASREngine {
        Qwen3ASREngine(
            model: phoneModel, modelStore: modelStore, longestPiece: phoneLongestPiece,
            mayDownload: false)
    }

    /// The files of a model in the models folder, to be held to what this engine knows
    /// of them, or nil for a model it has no sizes and fingerprints for.
    ///
    /// Asking this reads nothing and starts nothing: no MLX, no network.
    public static func files(of model: String, in modelStore: ModelStore = ModelStore())
        -> ModelFiles?
    {
        let name = variant(named: model)
        guard let published = published[name] else { return nil }
        return ModelFiles(
            folder: modelStore.folder(repository: repository, variant: name),
            files: published.files)
    }
}
