import Foundation
import SayingTypeCore
import WhisperKit

/// `TranscriptionEngine` backed by WhisperKit and Core ML.
///
/// This is the only type in the project allowed to import WhisperKit. Everything upstream
/// talks to the protocol, which is what keeps a future whisper.cpp, Qwen3-ASR or cloud
/// engine from rippling through the pipeline.
///
/// An actor because `WhisperKit` is an `open class` with no `Sendable` conformance, so the
/// isolation has to be owned here rather than assumed.
/// Carries a `WhisperKit` instance across an isolation boundary.
///
/// `WhisperKit` is an `open class` with no `Sendable` conformance, and its `transcribe`
/// methods are non-isolated and `async`, so calling one from inside an actor hands the
/// instance to the cooperative pool and Swift 6 rejects it. The unchecked conformance is
/// sound here for a specific reason and not as a convenience: the only reference lives in
/// the actor below, it is handed out solely inside that actor's own methods, and the actor
/// serialises them, so two calls can never touch the same instance concurrently. Anything
/// that stores a `WhisperKit` elsewhere breaks that argument.
private struct UncheckedBox<Value>: @unchecked Sendable {
    let value: Value
}

public actor WhisperKitEngine: TranscriptionEngine {

    /// The default model: OpenAI's large-v3-turbo, unquantised, 1.5 GB.
    ///
    /// Chosen on one person's real voice, twenty-five sentences, scored after correction.
    /// This model got 15.8% of characters wrong at 0.8 s a sentence; `small`, the previous
    /// default, 27.1% at 0.6 s; `base` 64.6%; the full large-v3 21.1% at 7 s, because its
    /// decoder is eight times as deep and every prompt token passes through all of it. The
    /// 626 MB quantised build of this same model got 17.8% and was slower, not faster.
    /// About eleven of those points are the speaker departing from the script, which every
    /// engine pays equally, so the real gap between models is wider than the figures look.
    ///
    /// An earlier note here said a quantised build of this model returned empty output
    /// whenever prompt tokens were supplied, and ranked it last for that. `decodeTwiceIfSilenced`
    /// describes a mechanism that does exactly that to any model, this one included.
    /// `docs/measurements.md` section 24 has the table.
    public static let defaultModel = "openai_whisper-large-v3-v20240930"

    public nonisolated let identifier: String
    private let modelName: String
    /// Whether to let WhisperKit split long audio on detected silence. Configurable because
    /// it changes what comes back on audio longer than one 30-second window, and the right
    /// setting had to be measured rather than assumed.
    public let usesVoiceActivityChunking: Bool
    /// How many times a window that fails the quality thresholds is retried at a higher
    /// sampling temperature.
    ///
    /// Zero here, against WhisperKit's default of 5, because the retries sample randomly.
    /// That is the mechanism behind both symptoms users report: start a sentence unclearly
    /// and `firstTokenLogProbThreshold` rejects the window, the retry samples at temperature
    /// 0.2 and upward, and what comes back is invented rather than misheard — the
    /// "(記者：…)" boilerplate Whisper learned from subtitles. It also made the same audio
    /// produce different text on every run, which Correct mode promises it will not.
    ///
    /// Measured on 118 seconds of speech, three runs each: with fallbacks the output varied
    /// run to run and recovered 16, 16 and 10 of 18 phrases; with none it was byte-identical
    /// every time and recovered 17. Determinism cost nothing here, and bought accuracy.
    public let temperatureFallbackCount: Int
    /// Where models are kept. SayingType's own folder rather than the library's default of
    /// `~/Documents/huggingface`; `UserLocations.modelsDirectory` says why.
    public let modelStore: ModelStore
    /// None by default. A Whisper decoder reads its prompt a token at a time on every
    /// sentence: thirty terms cost 0.7 s here, a third of a second for ten, and neither
    /// moved the error rate measurably once the model was large enough. The dictionary
    /// corrects the same terms after recognition for nothing. Pass a budget to bring the
    /// bias back for a smaller model or a vocabulary no correction can reach.
    public nonisolated let vocabularyTokenBudget: Int
    /// Offered, though this engine is not quick. Whisper listens to thirty seconds however
    /// little was said, so every attempt takes most of a second and the words arrive about
    /// a second after they were spoken, in steps. That is still sooner than after the key
    /// is released. WhisperKit checks for cancellation between tokens, and with the
    /// preview running the wait after release was shorter than without it, 0.97 s against
    /// 1.3 s, because the model had not been sitting idle.
    public nonisolated let previewsWhileSpeaking = true
    /// How unsure of its first word the model may be before a recording is taken for
    /// silence, as a log probability. See `decodeTwiceIfSilenced`.
    public let silenceGate: Float
    private var boxed: UncheckedBox<WhisperKit>?
    private var currentState: EngineState = .notReady

    /// WhisperKit's own first-token threshold, used wherever nothing better is known.
    static let librarySilenceGate: Float = -1.5

    /// Where the gate sits for a model, on measurement where there is one.
    ///
    /// For the default model, with the style example in the prompt, the first word of 25
    /// spoken sentences scored between -0.03 and -1.56. Six recordings with nothing said
    /// in them, three of them room tone cut from the pauses in those same recordings, scored
    /// between -2.56 and -4.15. The library's -1.5 sits inside the speech; -2.0 sits in the
    /// gap, and at -2.0 no sentence was lost and nothing was invented.
    ///
    /// `small` has no such gap. Its room tone scored up to -1.81 and its speech down to
    /// -2.24, so any gate either types "(字幕製作:…)" over silence or loses a sentence. It
    /// keeps the library's value, which loses two sentences in 25 and invents nothing, as
    /// does every model that has not been measured.
    static func measuredSilenceGate(for model: String) -> Float {
        model == defaultModel ? -2.0 : librarySilenceGate
    }

    /// The hub repository the models come from.
    static let repository = "argmaxinc/whisperkit-coreml"
    /// The parts a model folder must have before loading it is worth trying.
    static let requiredParts = [
        "MelSpectrogram.mlmodelc", "AudioEncoder.mlmodelc", "TextDecoder.mlmodelc",
    ]

    public init(
        model: String = WhisperKitEngine.defaultModel,
        usesVoiceActivityChunking: Bool = true,
        temperatureFallbackCount: Int = 0,
        vocabularyTokenBudget: Int = 0,
        silenceGate: Float? = nil,
        modelStore: ModelStore = ModelStore()
    ) {
        self.usesVoiceActivityChunking = usesVoiceActivityChunking
        self.temperatureFallbackCount = temperatureFallbackCount
        self.vocabularyTokenBudget = vocabularyTokenBudget
        self.silenceGate = silenceGate ?? Self.measuredSilenceGate(for: model)
        self.modelStore = modelStore
        modelName = model
        identifier = "whisperkit:\(model)"
    }

    public var state: EngineState { currentState }

    public func prepare(progress: @Sendable @escaping (Double) -> Void) async throws {
        guard boxed == nil else { return }
        currentState = .loading
        progress(0)
        do {
            boxed = try await loadPreferringDisk()
            currentState = .ready
            progress(1)
        } catch {
            currentState = .failed("\(error)")
            throw TranscriptionError.underlying("\(error)")
        }
    }

    /// The shortest recording handed to WhisperKit, in seconds.
    ///
    /// WhisperKit does not decode the last second of a clip (`windowClipTime`), which keeps
    /// a long recording from ending in an invented sentence, and so a clip under a second
    /// is never decoded at all. Synthesised "一二三", "測試", "你好" and "喂喂", each between
    /// 0.7 and 0.9 s, all came back empty; "測試一二三" at 1.4 s did not. A person testing
    /// the app says exactly that kind of thing first. See `AudioPadding`.
    static let minimumSeconds = 2.0

    public func transcribe(audio: [Float], context: RecognitionContext) async throws -> Transcript {
        let engine = try readyEngine()
        let started = ProcessInfo.processInfo.systemUptime
        let audio = AudioPadding.padded(audio, toAtLeast: Self.minimumSeconds)
        let chunking = Self.chunking(
            forSeconds: Double(audio.count) / 16000,
            allowed: usesVoiceActivityChunking
        )
        let results = try await decodeTwiceIfSilenced(context: context, engine: engine.value) {
            var options = $0
            options.chunkingStrategy = chunking
            return try await engine.value.transcribe(audioArray: audio, decodeOptions: options)
        }
        return try transcript(
            from: results,
            context: context,
            elapsed: ProcessInfo.processInfo.systemUptime - started
        )
    }

    /// A file goes through the same path as a recording made in memory, so that a short
    /// one is lengthened and a long one chunked by the same rules.
    public func transcribe(audioFile: URL, context: RecognitionContext) async throws -> Transcript {
        let samples: [Float]
        do {
            samples = try AudioProcessor.loadAudioAsFloatArray(fromPath: audioFile.path)
        } catch {
            throw TranscriptionError.underlying(
                "could not read \(audioFile.lastPathComponent): \(error)")
        }
        return try await transcribe(audio: samples, context: context)
    }

    // MARK: - Private

    /// Boxes the engine before it leaves the nonisolated initialiser.
    ///
    /// Swift 6.4 accepts `UncheckedBox(value: try await WhisperKit(configuration))` written
    /// inside the actor; 6.1, which the CI runner ships, rejects the unboxed `WhisperKit`
    /// crossing into it.
    private static func load(_ configuration: WhisperKitConfig) async throws
        -> UncheckedBox<WhisperKit>
    {
        UncheckedBox(value: try await WhisperKit(configuration))
    }

    /// Loads the model from disk when it is there, and downloads it only when it is not.
    ///
    /// With `download: true` WhisperKit asks the hub for the model's file list before it
    /// looks at what is already on disk, so every launch opened a connection and none could
    /// succeed offline. Handing it the folder with `download: false` skips that. The
    /// tokenizer is found the same way, in the hub layout under the same root, where the
    /// first download left it.
    ///
    /// If the folder is there but will not load, which is what an interrupted download looks
    /// like, the download path runs after all: it checks every file and fetches what is
    /// missing.
    /// The audio encoder on the GPU rather than the Neural Engine, which is WhisperKit's
    /// default on current systems.
    ///
    /// Measured on an M4 Pro with the default model and no prompt: 0.65 s a sentence
    /// against 0.82 s. The decoder stays where it was: moved to the GPU it was slower in
    /// both combinations tried. Only one machine has been measured, so this is a default to
    /// revisit, not a law.
    private static let compute = ModelComputeOptions(audioEncoderCompute: .cpuAndGPU)

    private func loadPreferringDisk() async throws -> UncheckedBox<WhisperKit> {
        if let folder = modelStore.installedFolder(
            repository: Self.repository, variant: modelName, requiredItems: Self.requiredParts)
        {
            let local = WhisperKitConfig(
                model: modelName,
                downloadBase: modelStore.root,
                modelFolder: folder.path,
                computeOptions: Self.compute,
                verbose: false,
                prewarm: false,
                load: true,
                download: false
            )
            if let loaded = try? await Self.load(local) { return loaded }
        }
        let remote = WhisperKitConfig(
            model: modelName,
            downloadBase: modelStore.root,
            modelRepo: Self.repository,
            computeOptions: Self.compute,
            verbose: false,
            prewarm: false,
            load: true,
            download: true
        )
        return try await Self.load(remote)
    }

    private func readyEngine() throws -> UncheckedBox<WhisperKit> {
        guard let boxed else { throw TranscriptionError.notPrepared }
        return boxed
    }

    /// Builds the decoder options, including the vocabulary bias.
    ///
    /// `promptTokens` takes token identifiers rather than text, which is why the Context
    /// Engine's output has to pass through the engine's own tokenizer. Special tokens are
    /// filtered out, because letting one into the prompt derails decoding.
    /// Whether to split this particular recording on detected silence.
    ///
    /// Only when it cannot fit in one window. Whisper's window is 30 seconds, so a normal
    /// dictation needs no chunking at all, and chunking it is not free: the splitter is an
    /// energy-based voice activity detector, and quiet speech, a distant microphone or a low
    /// input gain can read as silence, in which case real words are dropped before the
    /// recogniser ever sees them. That is a plausible cause of speech going undetected now
    /// and then, and it buys nothing under half a minute.
    static func chunking(forSeconds seconds: Double, allowed: Bool) -> ChunkingStrategy {
        guard allowed, seconds > 30 else { return .none }
        return .vad
    }

    private func decodeOptions(
        for context: RecognitionContext,
        engine: WhisperKit,
        prompted: Bool = true
    ) -> DecodingOptions {
        var options = DecodingOptions(
            verbose: false,
            task: .transcribe,
            language: context.language
        )
        // Split long audio on silence rather than at Whisper's fixed 30-second boundary.
        // Dictation is where this matters: a sentence that happens to straddle the boundary
        // gets cut mid-phrase, and the user sees a truncated result with no explanation.
        // WhisperKit falls back to its own energy detector when no VAD is configured.
        options.chunkingStrategy = usesVoiceActivityChunking ? .vad : .none
        options.temperatureFallbackCount = temperatureFallbackCount
        // Without the prompt the first word is scored differently, and the measured gate
        // was measured with it, so the second attempt goes back to the library's value.
        options.firstTokenLogProbThreshold = prompted ? silenceGate : Self.librarySilenceGate
        let prompt = prompted ? ContextEngine.promptText(for: context) : ""
        guard !prompt.isEmpty, let tokenizer = engine.tokenizer else {
            return options
        }
        let tokens =
            tokenizer
            .encode(text: " " + prompt)
            .filter { $0 < tokenizer.specialTokens.specialTokenBegin }
        guard !tokens.isEmpty else { return options }
        options.promptTokens = tokens
        options.usePrefillPrompt = true
        return options
    }

    /// Decodes with the prompt, and once more without it if that came back empty.
    ///
    /// WhisperKit stops a decode at its first token when the model is too unsure of that
    /// token, and leaves a retry at a higher temperature to produce the text. There are no
    /// retries here, so stopping is all that happens and the recording comes back empty.
    /// That is worth keeping, because it is the only thing that makes silence return
    /// nothing: the model's own no-speech probability read 0.000 for every recording tried,
    /// spoken or not, and with the threshold off two seconds of room tone came back as
    /// "謝謝大家" and digital silence as a request to like and subscribe. For a tool that
    /// writes what was said, nothing is the right answer to nothing.
    ///
    /// The cost is that the threshold cannot tell an unsure first word from no word. A
    /// prompt makes the first word less sure, since a sentence that could continue several
    /// ways has by definition a less likely first word, and then real speech is stopped
    /// too: one sentence in 25 came back empty with a one-sentence prompt, and whole with
    /// the threshold removed. Two things answer it. The gate is set from measurement where there is
    /// one, `measuredSilenceGate(for:)`. And a recording that comes back empty with the
    /// prompt is decoded once more without it, at the library's own threshold: speech the
    /// prompt cost is recovered, without its punctuation, and silence is still silence.
    /// The second attempt is as deterministic as the first and costs time only when the
    /// first was empty.
    private func decodeTwiceIfSilenced(
        context: RecognitionContext,
        engine: WhisperKit,
        decode: (DecodingOptions) async throws -> [TranscriptionResult]
    ) async throws -> [TranscriptionResult] {
        let prompted = decodeOptions(for: context, engine: engine)
        let first = try await decode(prompted)
        guard prompted.promptTokens != nil, Self.isEmpty(first) else { return first }
        return try await decode(decodeOptions(for: context, engine: engine, prompted: false))
    }

    private static func isEmpty(_ results: [TranscriptionResult]) -> Bool {
        results.allSatisfy { $0.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
    }

    private func transcript(
        from results: [TranscriptionResult],
        context: RecognitionContext,
        elapsed: Double
    ) throws -> Transcript {
        let heard =
            results
            .map(\.text)
            .joined()
            .trimmingCharacters(in: .whitespacesAndNewlines)
        // Over silence the model can hand its own prompt back as if it had been spoken.
        let text = ContextEngine.withoutEcho(of: context, in: heard)
        guard !text.isEmpty else { throw TranscriptionError.emptyResult }
        let segments = results.flatMap(\.segments).map {
            TranscriptSegment(
                text: $0.text,
                start: Double($0.start),
                end: Double($0.end)
            )
        }
        return Transcript(
            text: text,
            language: results.first?.language ?? context.language,
            segments: segments,
            duration: elapsed
        )
    }
}
