import Foundation
import SayingTypeCore
import Testing

@testable import Qwen3ASREngine

@Suite("Qwen3-ASR engine")
struct Qwen3ASREngineTests {

    // MARK: - Names

    @Test(
        "the engine is asked for by its own name, with or without a variant",
        arguments: ["qwen3-asr", "qwen3-asr:Qwen3-ASR-1.7B-8bit", "qwen3-asr:anything"])
    func handlesItsOwnNames(name: String) {
        #expect(Qwen3ASREngine.handles(name))
    }

    @Test(
        "other engines' names are not taken for this one",
        arguments: ["apple-speech", "openai_whisper-small", "qwen3", "qwen3-asrx", ""])
    func leavesOtherNamesAlone(name: String) {
        #expect(!Qwen3ASREngine.handles(name))
    }

    @Test("a bare engine name means the default model")
    func variantNames() {
        #expect(Qwen3ASREngine.variant(named: "qwen3-asr") == Qwen3ASREngine.defaultModel)
        #expect(Qwen3ASREngine.variant(named: "qwen3-asr:Other-Model") == "Other-Model")
        #expect(Qwen3ASREngine.variant(named: "Other-Model") == "Other-Model")
    }

    @Test("the identifier says which engine and which model")
    func identifier() {
        #expect(Qwen3ASREngine().identifier == "qwen3-asr:Qwen3-ASR-1.7B-8bit")
        #expect(Qwen3ASREngine(model: "qwen3-asr").identifier == "qwen3-asr:Qwen3-ASR-1.7B-8bit")
    }

    @Test("no vocabulary is sent unless asked for")
    func vocabularyBudget() {
        #expect(Qwen3ASREngine().vocabularyTokenBudget == 0)
        #expect(Qwen3ASREngine(vocabularyTokenBudget: 60).vocabularyTokenBudget == 60)
    }

    @Test("the engine offers to show the words while they are said")
    func offersPreviews() {
        #expect(Qwen3ASREngine().previewsWhileSpeaking)
    }

    // MARK: - Before loading

    @Test("an engine that has not loaded says so instead of transcribing")
    func refusesBeforePrepare() async {
        let engine = Qwen3ASREngine(modelStore: ModelStore(root: Self.emptyFolder()))
        #expect(await engine.state == .notReady)
        await #expect(throws: TranscriptionError.self) {
            try await engine.transcribe(audio: [0, 0, 0], context: RecognitionContext())
        }
    }

    @Test("a model that is neither on disk nor known is refused without touching the network")
    func unknownModelIsRefused() async {
        let engine = Qwen3ASREngine(
            model: "No-Such-Model", modelStore: ModelStore(root: Self.emptyFolder()))
        await #expect {
            try await engine.prepare { _ in }
        } throws: { error in
            "\(error)".contains("No-Such-Model")
        }
        guard case .failed = await engine.state else {
            Issue.record("the engine should have recorded that it failed")
            return
        }
    }

    @Test("a model folder is installed only when every file is there")
    func installedNeedsEveryFile() throws {
        let root = Self.emptyFolder()
        defer { try? FileManager.default.removeItem(at: root) }
        let store = ModelStore(root: root)
        #expect(!Qwen3ASREngine.isInstalled(in: store))

        let folder = store.folder(repository: "mlx-community", variant: Qwen3ASREngine.defaultModel)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        for file in Qwen3ASRModel.requiredFiles.dropLast() {
            try Data().write(to: folder.appendingPathComponent(file))
        }
        #expect(!Qwen3ASREngine.isInstalled(in: store))
        try Data().write(to: folder.appendingPathComponent(Qwen3ASRModel.requiredFiles.last ?? ""))
        #expect(Qwen3ASREngine.isInstalled(in: store))
        #expect(Qwen3ASREngine.isInstalled("qwen3-asr", in: store))
    }

    // MARK: - What may be downloaded

    @Test("the default model can be downloaded, from a fixed revision over HTTPS")
    func defaultModelIsPublished() throws {
        let published = try #require(Qwen3ASREngine.published[Qwen3ASREngine.defaultModel])
        #expect(published.source.scheme == "https")
        #expect(published.source.host == "huggingface.co")
        // A commit, forty hexadecimal digits, and not a branch that can move.
        let revision = published.source.pathComponents.last ?? ""
        #expect(revision.count == 40)
        let isHexadecimal = revision.allSatisfy { $0.isHexDigit }
        #expect(isHexadecimal)
        #expect(published.source.absoluteString.hasSuffix("/"))
    }

    @Test("every file the model needs has a size and a fingerprint")
    func everyRequiredFileIsFingerprinted() throws {
        let published = try #require(Qwen3ASREngine.published[Qwen3ASREngine.defaultModel])
        #expect(Set(published.files.map(\.name)) == Set(Qwen3ASRModel.requiredFiles))
        for file in published.files {
            #expect(file.bytes > 0)
            #expect(file.sha256.count == 64)
            let isLowercaseHexadecimal = file.sha256.allSatisfy { $0.isHexDigit && !$0.isUppercase }
            #expect(isLowercaseHexadecimal)
        }
    }

    // MARK: - Limits

    @Test(
        "the model may write generously for the length of the recording, and never endlessly",
        arguments: [(0.5, 48), (2.0, 48), (2.5, 60), (10.0, 240), (60.0, 1440)])
    func tokenLimit(seconds: Double, limit: Int) {
        #expect(Qwen3ASREngine.tokenLimit(forSeconds: seconds) == limit)
    }

    @Test(
        "stretches of a long recording are joined with a space only where the language uses them",
        arguments: [
            ("zh", ""), ("zh-TW", ""), ("ja", ""), ("yue", ""), ("th", ""), ("en", " "),
            ("fr-CA", " "),
        ])
    func separators(language: String, separator: String) {
        #expect(Qwen3ASREngine.separator(for: language) == separator)
    }

    /// Lengths the reference implementation reports for the same numbers of frames.
    @Test(
        "the encoder gives thirteen vectors a second, and a remainder halved three times",
        arguments: [
            (100, 13), (664, 86), (624, 81), (1339, 174), (50, 7), (1, 1), (99, 13), (101, 14),
            (200, 26), (8, 1), (9, 2), (6000, 780),
        ])
    func audioTokenCount(frames: Int, tokens: Int) {
        #expect(Qwen3ASRModel.audioTokenCount(frames: frames) == tokens)
    }

    @Test("a decision of silence needs the model to think it more likely than not")
    func silenceThreshold() {
        #expect(abs(Qwen3ASRModel.silenceThreshold - Float(log(0.5))) < 1e-6)
        #expect(Qwen3ASRModel.silenceThreshold < -0.02)
        #expect(Qwen3ASRModel.silenceThreshold > -1.6)
    }

    private static func emptyFolder() -> URL {
        FileManager.default.temporaryDirectory
            .appendingPathComponent("sayingtype-qwen-\(UUID().uuidString)", isDirectory: true)
    }
}
