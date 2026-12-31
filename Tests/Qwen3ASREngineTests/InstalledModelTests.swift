import Foundation
import Testing

@testable import Qwen3ASREngine
@testable import SayingTypeCore

/// What the real model does, on a machine that has it.
///
/// Every other suite here runs without the model, which is 2.5 GB and is neither in the
/// repository nor fetched by a test. These run only where a person has already installed it
/// and generated the synthesised recordings (`Scripts/make-fixture-audio.sh`), and are
/// skipped everywhere else, CI included. They are the only automatic check that the pieces
/// the other suites cover one at a time still produce text when put together.
@Suite("Qwen3-ASR with the installed model", .enabled(if: InstalledModel.isAvailable), .serialized)
struct InstalledModelTests {

    @Test("silence comes back as nothing")
    func silence() async throws {
        let engine = try await InstalledModel.engine()
        await #expect(throws: TranscriptionError.self) {
            try await engine.transcribe(
                audio: [Float](repeating: 0, count: 32_000), context: RecognitionContext())
        }
    }

    /// Asked to write Chinese over silence with a list of terms in front of it, the model
    /// recites the list. Letting it name the language first is what prevents that.
    @Test("silence comes back as nothing even with vocabulary to recite")
    func silenceWithVocabulary() async throws {
        let engine = try await InstalledModel.engine()
        let context = RecognitionContext(vocabulary: ["《奧德賽》", "《鼠疫》", "卡繆", "WhisperKit"])
        await #expect(throws: TranscriptionError.self) {
            try await engine.transcribe(
                audio: [Float](repeating: 0, count: 32_000), context: context)
        }
    }

    @Test("a spoken sentence comes back as that sentence")
    func speech() async throws {
        let engine = try await InstalledModel.engine()
        let transcript = try await engine.transcribe(
            audioFile: InstalledModel.recording, context: RecognitionContext())
        // The model writes Simplified characters; the pipeline converts them afterwards.
        let heard = ScriptNormalizer().convert(transcript.text)
        let score = CharacterErrorRate.score(reference: InstalledModel.spoken, hypothesis: heard)
        #expect(score.rate < 0.1, "heard: \(heard)")
    }

    /// What makes a preview affordable: the attempt in hand when the key is released has
    /// to get out of the way of the one that matters.
    @Test("an attempt nobody wants any more is given up, not finished")
    func cancellation() async throws {
        let engine = try await InstalledModel.engine()
        let sentence = try AudioFile.samples(at: InstalledModel.recording)
        // Forty seconds, which takes seconds to write out in full.
        let samples = (0..<6).flatMap { _ in sentence }
        let attempt = Task {
            try await engine.transcribe(audio: samples, context: RecognitionContext())
        }
        try await Task.sleep(for: .milliseconds(300))
        let cancelled = ContinuousClock.now
        attempt.cancel()
        await #expect(throws: CancellationError.self) { try await attempt.value }
        #expect(ContinuousClock.now - cancelled < .seconds(3))

        // And the engine is none the worse for it.
        let transcript = try await engine.transcribe(
            audioFile: InstalledModel.recording, context: RecognitionContext())
        #expect(!transcript.text.isEmpty)
    }

    @Test("a recording longer than one stretch is read in pieces and joined")
    func longRecording() async throws {
        let engine = try await InstalledModel.engine()
        let sentence = try AudioFile.samples(at: InstalledModel.recording)
        // A second of quiet between repetitions, as a person pausing would leave.
        let pause = [Float](repeating: 0, count: 16_000)
        var samples: [Float] = []
        let repetitions = Int(Qwen3ASREngine.maximumSeconds * 16_000) / sentence.count + 2
        for _ in 0..<repetitions { samples += sentence + pause }
        #expect(Double(samples.count) / 16_000 > Qwen3ASREngine.maximumSeconds)

        let transcript = try await engine.transcribe(audio: samples, context: RecognitionContext())
        let heard = ScriptNormalizer().convert(transcript.text)
        let reference = String(repeating: InstalledModel.spoken, count: repetitions)
        let score = CharacterErrorRate.score(reference: reference, hypothesis: heard)
        #expect(score.rate < 0.1, "heard: \(heard)")
    }

    /// The recording is cut where a person stopped to think, halfway through a sentence.
    /// The model, given what comes before the cut alone, closes it with a full stop.
    ///
    /// Another sentence comes first and not this one again: a model that has just written
    /// a sentence several times over finishes it when only half of it has been said.
    @Test("a long recording cut inside a sentence has no full stop there")
    func cutInsideASentence() async throws {
        let engine = try await InstalledModel.engine()
        let other = try AudioFile.samples(at: InstalledModel.otherRecording)
        let sentence = try AudioFile.samples(at: InstalledModel.recording)
        // Its comma, which is the longest quiet anywhere in the middle of it.
        let comma = AudioSplitting.quietestPoint(
            in: sentence, from: sentence.count / 4, to: sentence.count * 3 / 4, window: 1_600)

        // A room's quiet between the sentences, and none at all at the comma, so that the
        // quietest moment in the five seconds before the limit is there.
        var state: UInt32 = 1
        func room(_ count: Int) -> [Float] {
            (0..<count).map { _ in
                state = state &* 1_664_525 &+ 1_013_904_223
                return (Float(state >> 16) / 65_536 - 0.5) * 0.004
            }
        }
        let second = 16_000
        let samples =
            other + room(57 * second - other.count - comma)
            + sentence[..<comma] + [Float](repeating: 0, count: second) + sentence[comma...]
            + room(second) + other
        let first = AudioSplitting.pieces(of: samples, atMost: Qwen3ASREngine.maximumSeconds)[0]
        #expect((57 * second..<58 * second).contains(first.upperBound))

        let transcript = try await engine.transcribe(audio: samples, context: RecognitionContext())
        // The model puts titles in brackets of its own accord, and not every time.
        let heard = ScriptNormalizer().convert(transcript.text).filter { !"《》".contains($0) }
        #expect(heard.contains("鼠疫，我覺得"), "heard: \(heard)")
    }
}

enum InstalledModel {
    /// The sentence `Scripts/make-fixture-audio.sh` synthesises as `acceptance-001.wav`.
    static let spoken = "我昨天讀奧德賽跟鼠疫，我覺得卡繆對荒謬的處理跟異鄉人有點不同。"

    static let recording = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent()  // Qwen3ASREngineTests
        .deletingLastPathComponent()  // Tests
        .appendingPathComponent("Fixtures/audio/acceptance-001.wav")

    /// Another of the script's sentences, for where the same one twice would mislead.
    static let otherRecording = recording.deletingLastPathComponent()
        .appendingPathComponent("tech-vocabulary.wav")

    static var isAvailable: Bool {
        Qwen3ASREngine.isInstalled(in: ModelStore())
            && [recording, otherRecording].allSatisfy {
                FileManager.default.fileExists(atPath: $0.path)
            }
    }

    /// One engine for the whole suite, so the model is loaded once.
    private static let shared = Qwen3ASREngine()

    static func engine() async throws -> Qwen3ASREngine {
        try await shared.prepare { _ in }
        return shared
    }
}
