import AVFoundation
import Foundation
import SayingTypeCore
import Speech
import os

/// Carries a non-Sendable Apple object across isolation.
///
/// Sound for the same reason the equivalent in WhisperKitEngine is: the recogniser and its
/// request are created, used and discarded inside one actor-isolated call, and the only
/// thing that touches them concurrently is the recognition callback, which Speech serialises
/// on its own queue.
private struct UncheckedBox<Value>: @unchecked Sendable {
    let value: Value
}

/// Recognition through the speech engine built into macOS.
///
/// This exists because Whisper is not the right model for everyone. On Taiwanese Mandarin
/// Apple's recogniser is a different kind of system: trained on this variety rather than on
/// a hundred languages at once, and it does not hallucinate when it is unsure — where
/// Whisper invents fluent text from subtitle boilerplate, this returns less, or nothing.
/// For a tool whose whole promise is "what you said is what gets written", returning nothing
/// is the better failure.
///
/// Three things make it fit the product rather than merely work:
///
/// `requiresOnDeviceRecognition` is set and not optional. Without it the request is free to
/// go to Apple's servers, which would break the one promise this tool makes. It is checked
/// before every request, and the engine refuses rather than quietly going online.
///
/// `contextualStrings` is the same seam `promptTokens` fills for Whisper, so the Context
/// Engine keeps working unchanged: the dictionary's canonical terms bias this recogniser too.
///
/// `addsPunctuation` lets the recogniser punctuate. That overlaps the rule engine, which has
/// authority over punctuation, but the layers resolve it: the rules run afterwards and are
/// idempotent, so punctuation that is already correct is left alone.
///
/// And one thing it does that has to be undone: it answers in pieces, divided where the
/// speaker stopped, and its final result is the last piece alone. Every piece is kept and
/// they are joined; `SpokenPieces` says how and what was lost before it did.
public actor AppleSpeechEngine: TranscriptionEngine {

    private static let log = Logger(subsystem: "dev.sayingtype.SayingType", category: "speech")

    public enum EngineError: Error, CustomStringConvertible {
        case notAuthorised(SFSpeechRecognizerAuthorizationStatus)
        case cannotAskFromHere
        case unsupportedLanguage(String)
        case onDeviceUnavailable(String)
        case recognitionFailed(String)

        public var description: String {
            switch self {
            case .notAuthorised(let status):
                "speech recognition is not authorised (status \(status.rawValue))"
            case .cannotAskFromHere:
                """
                macOS has not been asked whether this program may use speech recognition, \
                and a command-line program cannot ask. The built-in engine works from \
                SayingType.app only
                """
            case .unsupportedLanguage(let language):
                "macOS has no speech recogniser for \(language)"
            case .onDeviceUnavailable(let language):
                """
                macOS can recognise \(language) only by sending audio to Apple. SayingType \
                will not do that, so this engine is unavailable for \(language)
                """
            case .recognitionFailed(let reason):
                "speech recognition failed: \(reason)"
            }
        }
    }

    public nonisolated let identifier = "apple-speech"

    private let language: String
    private var recogniser: SFSpeechRecognizer?
    private var prepared = false

    public init(language: String = "zh-TW") {
        self.language = language
    }

    public var state: EngineState {
        prepared ? .ready : .notReady
    }

    public func prepare(progress: @Sendable @escaping (Double) -> Void) async throws {
        progress(0)
        let status = try await Self.authorise()
        guard status == .authorized else { throw EngineError.notAuthorised(status) }

        progress(0.5)
        guard let recogniser = SFSpeechRecognizer(locale: Locale(identifier: language)) else {
            throw EngineError.unsupportedLanguage(language)
        }
        // Checked here rather than per request so the failure arrives at launch, where it can
        // be explained, instead of after someone has already spoken a sentence.
        guard recogniser.supportsOnDeviceRecognition else {
            throw EngineError.onDeviceUnavailable(language)
        }
        self.recogniser = recogniser
        prepared = true
        progress(1)
    }

    private static func authorise() async throws -> SFSpeechRecognizerAuthorizationStatus {
        let current = SFSpeechRecognizer.authorizationStatus()
        guard current == .notDetermined else { return current }
        // Asking without a usage description is not refused, it is fatal: macOS kills the
        // process with SIGABRT inside `requestAuthorization`, and nothing here can catch
        // that. The app's Info.plist carries the description. A bare executable such as the
        // command-line tool has none, so there the question must not be put at all. Measured:
        // `sayingtype bench` died on its first engine and never reached the others.
        guard Bundle.main.object(forInfoDictionaryKey: "NSSpeechRecognitionUsageDescription") != nil
        else { throw EngineError.cannotAskFromHere }
        return await withCheckedContinuation { continuation in
            SFSpeechRecognizer.requestAuthorization { continuation.resume(returning: $0) }
        }
    }

    public func transcribe(audio: [Float], context: RecognitionContext) async throws
        -> Transcript
    {
        guard let recogniser else { throw EngineError.recognitionFailed("not prepared") }
        let started = ProcessInfo.processInfo.systemUptime

        let request = SFSpeechAudioBufferRecognitionRequest()
        configure(request, with: context)
        for buffer in Self.buffers(from: audio) {
            request.append(buffer)
        }
        request.endAudio()

        let pieces = try await Self.run(
            UncheckedBox(value: request as SFSpeechRecognitionRequest),
            on: UncheckedBox(value: recogniser)
        )
        return try Self.transcript(
            from: pieces,
            language: language,
            elapsed: ProcessInfo.processInfo.systemUptime - started
        )
    }

    public func transcribe(audioFile: URL, context: RecognitionContext) async throws
        -> Transcript
    {
        guard let recogniser else { throw EngineError.recognitionFailed("not prepared") }
        let started = ProcessInfo.processInfo.systemUptime

        let request = SFSpeechURLRecognitionRequest(url: audioFile)
        configure(request, with: context)

        let pieces = try await Self.run(
            UncheckedBox(value: request as SFSpeechRecognitionRequest),
            on: UncheckedBox(value: recogniser)
        )
        return try Self.transcript(
            from: pieces,
            language: language,
            elapsed: ProcessInfo.processInfo.systemUptime - started
        )
    }

    private func configure(_ request: SFSpeechRecognitionRequest, with context: RecognitionContext)
    {
        // Not a preference. Without this the request may be served over the network, and
        // nothing in this product is allowed to leave the machine.
        request.requiresOnDeviceRecognition = true
        // A piece the recogniser has finished with is reported whether or not partial
        // results are asked for; these would be its guesses on the way, which nothing uses.
        request.shouldReportPartialResults = false
        request.taskHint = .dictation
        if !context.vocabulary.isEmpty {
            request.contextualStrings = context.vocabulary
        }
        if #available(macOS 13.0, *) {
            request.addsPunctuation = true
        }
    }

    /// Bridges the callback API to async: collects every piece and resumes exactly once.
    ///
    /// A result is a finished piece when it is final or carries the metadata the
    /// recogniser attaches to a piece it has done with. What comes back is the pieces
    /// and not a result, so nothing of Speech's crosses into the actor.
    ///
    /// An error after something was heard does not take that away. The recogniser ends a
    /// recording whose last seconds are silence without complaint, but nothing promises
    /// it always will, and what a person said before is still what they said.
    private static func run(
        _ request: UncheckedBox<SFSpeechRecognitionRequest>,
        on recogniser: UncheckedBox<SFSpeechRecognizer>
    ) async throws -> SpokenPieces {
        let collector = Collector()
        return try await withCheckedThrowingContinuation { continuation in
            recogniser.value.recognitionTask(with: request.value) { result, error in
                if let result, result.isFinal || result.speechRecognitionMetadata != nil {
                    let heard = result.bestTranscription
                    collector.add(
                        text: heard.formattedString,
                        segments: heard.segments.map {
                            TranscriptSegment(
                                text: $0.substring,
                                start: $0.timestamp,
                                end: $0.timestamp + $0.duration
                            )
                        })
                }
                if let error {
                    let failure = failure(error)
                    collector.finish { pieces in
                        guard !pieces.isEmpty else {
                            continuation.resume(throwing: failure)
                            return
                        }
                        // Silence after the last words is no fault. Anything else is
                        // worth a line, without which a short answer has no explanation.
                        if !(failure is TranscriptionError) {
                            let count = pieces.pieces.count
                            log.error("recognition ended in an error; kept \(count) pieces")
                        }
                        continuation.resume(returning: pieces)
                    }
                    return
                }
                guard let result, result.isFinal else { return }
                collector.finish { continuation.resume(returning: $0) }
            }
        }
    }

    /// The recogniser's way of saying nobody spoke is an error, and this says it the way
    /// the other engines do.
    private static func failure(_ error: Error) -> Error {
        let error = error as NSError
        if error.domain == "kAFAssistantErrorDomain", error.code == 1110 {
            return TranscriptionError.emptyResult
        }
        return error
    }

    /// The pieces so far, and whether the answer has been given.
    ///
    /// The recognition callback fires more than once and can report an error after a final
    /// result; resuming a continuation twice is a crash, so the first outcome wins.
    private final class Collector: @unchecked Sendable {
        private let lock = NSLock()
        private var pieces = SpokenPieces()
        private var done = false

        func add(text: String, segments: [TranscriptSegment]) {
            lock.lock()
            defer { lock.unlock() }
            guard !done else { return }
            pieces.add(text: text, segments: segments)
        }

        func finish(_ body: (SpokenPieces) -> Void) {
            lock.lock()
            let first = !done
            done = true
            let pieces = pieces
            lock.unlock()
            if first { body(pieces) }
        }
    }

    private static func transcript(
        from pieces: SpokenPieces,
        language: String,
        elapsed: Double
    ) throws -> Transcript {
        let text = pieces.text(language: language)
        guard !text.isEmpty else { throw TranscriptionError.emptyResult }
        // How many pieces, never what was in them. One is a sentence said in a breath;
        // more is a dictation with pauses, which is where text used to be lost.
        log.notice("recognised in \(pieces.pieces.count) pieces, \(text.count) characters")
        return Transcript(
            text: text,
            language: language,
            segments: pieces.segments,
            duration: elapsed
        )
    }

    /// Packs the sample array into buffers the request will accept.
    ///
    /// The samples are 16 kHz mono float, which is what the recorder produces and what
    /// Whisper wants; the format is declared rather than converted so nothing is resampled
    /// twice.
    static func buffers(from samples: [Float], chunk: Int = 16000) -> [AVAudioPCMBuffer] {
        guard
            let format = AVAudioFormat(
                commonFormat: .pcmFormatFloat32,
                sampleRate: 16000,
                channels: 1,
                interleaved: false
            )
        else { return [] }

        var buffers: [AVAudioPCMBuffer] = []
        var offset = 0
        while offset < samples.count {
            let count = min(chunk, samples.count - offset)
            guard
                let buffer = AVAudioPCMBuffer(
                    pcmFormat: format,
                    frameCapacity: AVAudioFrameCount(count)
                ),
                let channel = buffer.floatChannelData?[0]
            else { break }
            samples.withUnsafeBufferPointer { source in
                channel.update(from: source.baseAddress! + offset, count: count)
            }
            buffer.frameLength = AVAudioFrameCount(count)
            buffers.append(buffer)
            offset += count
        }
        return buffers
    }
}
