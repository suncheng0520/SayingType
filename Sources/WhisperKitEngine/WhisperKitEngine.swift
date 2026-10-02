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

    /// The default model.
    ///
    /// `openai_whisper-small` rather than a larger one, on measurement rather than on
    /// published benchmarks. With dictionary terms in the decoder prompt it produced
    /// essentially correct Traditional Chinese, loaded in 23 seconds, and is 477 MB. The
    /// quantised large-v3-turbo returned EMPTY output whenever prompt tokens were supplied,
    /// took 139 seconds to load, emitted almost entirely Simplified text and no punctuation
    /// at all. Benchmarks that do not exercise prompt biasing rank these the other way
    /// round. See `docs/measurements.md`.
    public static let defaultModel = "openai_whisper-small"

    public nonisolated let identifier: String
    private let modelName: String
    private var boxed: UncheckedBox<WhisperKit>?
    private var currentState: EngineState = .notReady

    public init(model: String = WhisperKitEngine.defaultModel) {
        modelName = model
        identifier = "whisperkit:\(model)"
    }

    public var state: EngineState { currentState }

    public func prepare(progress: @Sendable @escaping (Double) -> Void) async throws {
        guard boxed == nil else { return }
        currentState = .loading
        progress(0)
        do {
            let configuration = WhisperKitConfig(
                model: modelName,
                verbose: false,
                prewarm: false,
                load: true,
                download: true
            )
            boxed = UncheckedBox(value: try await WhisperKit(configuration))
            currentState = .ready
            progress(1)
        } catch {
            currentState = .failed("\(error)")
            throw TranscriptionError.underlying("\(error)")
        }
    }

    public func transcribe(audio: [Float], context: RecognitionContext) async throws -> Transcript {
        let engine = try readyEngine()
        let started = ProcessInfo.processInfo.systemUptime
        let options = decodeOptions(for: context, engine: engine.value)
        let results = try await engine.value.transcribe(
            audioArray: audio,
            decodeOptions: options
        )
        return try transcript(
            from: results,
            context: context,
            elapsed: ProcessInfo.processInfo.systemUptime - started
        )
    }

    public func transcribe(audioFile: URL, context: RecognitionContext) async throws -> Transcript {
        let engine = try readyEngine()
        let started = ProcessInfo.processInfo.systemUptime
        // This overload does not throw; a failure arrives as a nil entry.
        let options = decodeOptions(for: context, engine: engine.value)
        let results = await engine.value.transcribe(
            audioPaths: [audioFile.path],
            decodeOptions: options
        )
        guard let first = results.first, let unwrapped = first else {
            throw TranscriptionError.underlying("could not read \(audioFile.lastPathComponent)")
        }
        return try transcript(
            from: unwrapped,
            context: context,
            elapsed: ProcessInfo.processInfo.systemUptime - started
        )
    }

    // MARK: - Private

    private func readyEngine() throws -> UncheckedBox<WhisperKit> {
        guard let boxed else { throw TranscriptionError.notPrepared }
        return boxed
    }

    /// Builds the decoder options, including the vocabulary bias.
    ///
    /// `promptTokens` takes token identifiers rather than text, which is why the Context
    /// Engine's output has to pass through the engine's own tokenizer. Special tokens are
    /// filtered out, because letting one into the prompt derails decoding.
    private func decodeOptions(
        for context: RecognitionContext,
        engine: WhisperKit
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
        options.chunkingStrategy = .vad
        guard !context.vocabulary.isEmpty, let tokenizer = engine.tokenizer else {
            return options
        }
        let prompt = ContextEngine.promptText(for: context.vocabulary)
        let tokens =
            tokenizer
            .encode(text: " " + prompt)
            .filter { $0 < tokenizer.specialTokens.specialTokenBegin }
        guard !tokens.isEmpty else { return options }
        options.promptTokens = tokens
        options.usePrefillPrompt = true
        return options
    }

    private func transcript(
        from results: [TranscriptionResult],
        context: RecognitionContext,
        elapsed: Double
    ) throws -> Transcript {
        let text =
            results
            .map(\.text)
            .joined()
            .trimmingCharacters(in: .whitespacesAndNewlines)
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
