import Foundation
import MLX
import SayingTypeCore
import Testing

@testable import Qwen3ASREngine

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

    // MARK: - When MLX cannot compute

    /// What a refusal of the graphics processor would be to the engine, rehearsed with an
    /// error MLX can be relied on to make: the inverse of a matrix that has none, asked of
    /// the processor. Like a refused command buffer it is written down without complaint
    /// and fails when it is computed, on a thread of MLX's own, and MLX carries it to
    /// whatever on the graphics processor was waiting for it, and from there to whoever
    /// waits for that. **Nobody has seen a real refusal with this MLX**; this shows what
    /// the engine does with an error at each place, and that the model is none the worse,
    /// for this error.
    @Test(
        "MLX failing where it computes is an error with its words, and the next sentence is right",
        arguments: Qwen3ASRModel.Compute.allCases)
    func failureIsThrown(at place: Qwen3ASRModel.Compute) async throws {
        let engine = try await InstalledModel.engine()
        let context = RecognitionContext()
        let before = try await engine.transcribe(
            audioFile: InstalledModel.recording, context: context)

        await engine.spoil { reached, array in
            reached == place ? Self.spoiled(array) : array
        }
        await #expect {
            try await engine.transcribe(audioFile: InstalledModel.recording, context: context)
        } throws: { error in
            guard case TranscriptionError.underlying(let words) = error else { return false }
            return words.hasPrefix("MLX Error:") && !words.contains(".cpp")
        }
        await engine.spoil(nil)

        #expect(await engine.state == .ready)
        let after = try await engine.transcribe(
            audioFile: InstalledModel.recording, context: context)
        #expect(after.text == before.text)
        #expect(after.segments.count == before.segments.count)
    }

    /// The step begun last in every sentence is never read. When it was the one that
    /// failed, the next sentence was refused for it, three times of three, until a decode
    /// began by hearing what the one before had left.
    @Test("a failure in the step a sentence throws away is not the next sentence's")
    func failureNobodyRead() async throws {
        let engine = try await InstalledModel.engine()
        let context = RecognitionContext()
        let steps = Counter()
        await engine.spoil { place, array in
            if place == .nextStep { steps.add() }
            return array
        }
        let before = try await engine.transcribe(
            audioFile: InstalledModel.recording, context: context)
        let last = steps.count

        steps.clear()
        await engine.spoil { place, array in
            guard place == .nextStep else { return array }
            steps.add()
            return steps.count == last ? Self.spoiled(array) : array
        }
        let during = try await engine.transcribe(
            audioFile: InstalledModel.recording, context: context)
        await engine.spoil(nil)
        #expect(steps.count == last)
        #expect(during.text == before.text)

        let after = try await engine.transcribe(
            audioFile: InstalledModel.recording, context: context)
        #expect(after.text == before.text)
    }

    /// The array, with something added to it that MLX cannot compute.
    private static func spoiled(_ array: MLXArray) -> MLXArray {
        // Nothing but zeros has no inverse. (The factor of a matrix that has none was
        // tried first: MLX computes that without a word.)
        let failing = MLX.inv(MLXArray.zeros([2, 2]), stream: .cpu).sum()
        return array + failing.asType(array.dtype)
    }

    /// Asked only between the steps of one decode, which are one after another.
    private final class Counter: @unchecked Sendable {
        private(set) var count = 0
        func add() { count += 1 }
        func clear() { count = 0 }
    }

    // MARK: - Letting the model go

    @Test("a model let go gives its memory back, and loaded again writes the same")
    func release() async throws {
        let engine = try await InstalledModel.engine()
        let context = RecognitionContext()
        let before = try await engine.transcribe(
            audioFile: InstalledModel.recording, context: context)
        let held = Memory.activeMemory

        await engine.release()
        #expect(await engine.state == .notReady)
        await #expect(throws: TranscriptionError.self) {
            try await engine.transcribe(audioFile: InstalledModel.recording, context: context)
        }
        // The weights are 2.5 GB; a gigabyte is asked so that the test says "most of it"
        // and not a figure that moves with MLX.
        let freed = held - Memory.activeMemory
        #expect(freed > 1 << 30, "freed \(freed >> 20) MB of \(held >> 20)")
        // And it did not go into what MLX keeps for reuse. Sixteen megabytes, and not
        // none, because other tests are making small arrays of their own meanwhile.
        #expect(Memory.cacheMemory < 16 << 20, "MLX kept \(Memory.cacheMemory >> 20) MB")

        try await engine.prepare { _ in }
        #expect(await engine.state == .ready)
        let after = try await engine.transcribe(
            audioFile: InstalledModel.recording, context: context)
        #expect(after.text == before.text)
    }
}

enum InstalledModel {
    /// The sentence `Scripts/make-fixture-audio.sh` synthesises as `acceptance-001.wav`.
    static let spoken = "我昨天讀奧德賽跟鼠疫，我覺得卡繆對荒謬的處理跟異鄉人有點不同。"

    static let recording = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent()  // Qwen3ASREngineTests
        .deletingLastPathComponent()  // Tests
        .appendingPathComponent("Fixtures/audio/acceptance-001.wav")

    static var isAvailable: Bool {
        Qwen3ASREngine.isInstalled(in: ModelStore())
            && FileManager.default.fileExists(atPath: recording.path)
    }

    /// One engine for the whole suite, so the model is loaded once.
    private static let shared = Qwen3ASREngine()

    static func engine() async throws -> Qwen3ASREngine {
        try await shared.prepare { _ in }
        return shared
    }
}
