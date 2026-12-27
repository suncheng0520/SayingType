import Foundation
import Qwen3ASREngine
import SayingTypeCore
import SayingTypePhone

/// The model a person may choose on the phone in place of the built-in recogniser:
/// which it is, where its files are, and what is made to use it.
///
/// When it is made, loaded, asked and let go is `ModelRunner`'s to carry out and
/// `ModelUse`'s to decide, both in `SayingTypePhone` and tested there. Whether its files
/// are the right ones is `ModelFiles`'s to find, in the engine's target and tested
/// there. Nothing in this file decides anything.
enum PhoneModel {
    /// Qwen3-ASR's smaller model, 8-bit: a gigabyte on disk and in memory, and the one
    /// that was measured on a phone (`docs/measurements.md` sections 62 and 63).
    static let name = Qwen3ASREngine.phoneModel
    static let shownName = "Qwen3-ASR 0.6B"

    /// The app's models folder. Nothing is made by naming it.
    static let store = ModelStore()

    /// The model's files, held to the engine's table of them. In a simulator too: the
    /// files are real ones or none, though nothing there can load them.
    static let files = Qwen3ASREngine.files(of: name, in: store)

    /// There while the model is being loaded. In the models folder, which is there
    /// whenever a load can begin, and out of the model's own, which a copy is made onto
    /// and deleting empties.
    static let loadMark = LoadMark(file: store.root.appendingPathComponent("loading"))

    #if targetEnvironment(simulator)
        /// What the phone would say is left to the app; nothing does, in a simulator.
        static var memoryLeft: Int? { Demo.memoryLeft }

        static func make() -> any ChosenModel {
            StandInModel(behaviour: StandInModel.Behaviour(named: Demo.model), text: Demo.text)
        }
    #else
        /// Megabytes the phone still allows the app, asked now.
        static var memoryLeft: Int? { Int(os_proc_available_memory() >> 20) }

        static func make() -> any ChosenModel { ModelOnThePhone() }
    #endif
}

/// How the model's files stand, as far as the app has looked.
///
/// **Only `whole` lets the model be chosen or loaded**: every file there, at its size,
/// and read and found to be the file it should be.
enum ModelFilesStanding: Equatable {
    /// Nobody has asked: the model is not chosen and its sheet was never opened.
    case notLooked
    case nothing
    /// All there at their sizes, and being read. It takes seconds.
    case checking
    case whole
    /// A file is missing or cut short.
    case incomplete
    /// A file is its size and is not the file it should be.
    case wrongContents

    init(_ fault: ModelFiles.Fault) {
        self = fault.isIncomplete ? .incomplete : .wrongContents
    }
}

#if !targetEnvironment(simulator)
    /// The engine the Mac uses, made so that it fetches nothing and decodes a long
    /// recording in halves of a minute.
    ///
    /// **This is the one place in the app that makes a `Qwen3ASREngine`**, and
    /// `PhoneModel.make` is the one place that makes this. Until a person has chosen the
    /// model with its files on the phone, nothing calls it, and nothing is asked of MLX:
    /// no graphics device is made, no thread started, no file read. What MLX does for
    /// everybody, because it is linked, is what six of its files set up when the program
    /// is loaded: names, constants and the count of processors.
    struct ModelOnThePhone: ChosenModel {
        private let engine = Qwen3ASREngine.forThePhone(modelStore: PhoneModel.store)

        func load() async throws {
            try await engine.prepare { _ in }
        }

        func letGo() async {
            await engine.release()
        }

        func write(_ samples: [Float]) async throws -> String? {
            // As the Mac asks it: the language named, no vocabulary sent.
            let context = RecognitionContext(language: "zh", profile: "writing")
            do {
                return try await engine.transcribe(audio: samples, context: context).text
            } catch TranscriptionError.emptyResult {
                return nil
            }
        }
    }
#else
    /// What stands in for the model in a simulator, where MLX does not run, so that every
    /// path the app takes with it can be run and photographed. It hears nothing: what it
    /// "writes" is the sentence the photograph was given, in Simplified as the real one
    /// writes, so that a photograph shows what a phone would.
    actor StandInModel: ChosenModel {

        enum Behaviour: String {
            /// Loads at once and writes the sentence in a quarter of a second.
            case answers
            /// Loads at once and hears nothing.
            case silent
            /// Loads at once and throws when asked for a sentence.
            case refuses
            /// Loads at once and never comes back, called off or not.
            case hangs
            /// Loads at once and is slower than any deadline, but stops when called off.
            case slow
            /// Takes longer to load than a short sentence has.
            case loading
            /// Will not load.
            case broken

            init(named name: String?) {
                self = name.flatMap(Behaviour.init) ?? .answers
            }
        }

        struct Refused: Error {}

        private let behaviour: Behaviour
        private let text: String

        init(behaviour: Behaviour, text: String?) {
            self.behaviour = behaviour
            let text = text ?? ""
            self.text =
                text.applyingTransform(StringTransform("Hant-Hans"), reverse: false) ?? text
        }

        func load() async throws {
            switch behaviour {
            case .broken: throw Refused()
            case .loading: try? await Task.sleep(for: .seconds(8))
            default: break
            }
        }

        func letGo() async {}

        // Not one of the actor's own: a write that never returns must not keep the
        // stand-in from being asked anything else, as the real one would.
        nonisolated func write(_ samples: [Float]) async throws -> String? {
            switch behaviour {
            case .refuses:
                throw Refused()
            case .hangs:
                // Deaf to being called off, as a decode stuck in one long compute is.
                await withUnsafeContinuation { (_: UnsafeContinuation<Void, Never>) in }
                return nil
            case .slow:
                try await Task.sleep(for: .seconds(60))
                return text
            case .silent:
                try await Task.sleep(for: .seconds(0.25))
                return nil
            case .answers, .loading, .broken:
                try await Task.sleep(for: .seconds(0.25))
                return text
            }
        }
    }

    /// What stands in for the built-in recogniser in a simulator, which has none and
    /// would ask a person's permission to listen. Like the real one, it ends a sentence
    /// with no full stop.
    struct StandInRecogniser: TranscriptionEngine {
        let text: String
        let identifier = "stand-in"
        let vocabularyTokenBudget = 0
        var state: EngineState { .ready }

        func prepare(progress: @Sendable @escaping (Double) -> Void) async throws {}

        func transcribe(audio: [Float], context: RecognitionContext) async throws -> Transcript {
            try await Task.sleep(for: .seconds(0.2))
            let written = text.hasSuffix("。") ? String(text.dropLast()) : text
            guard !written.isEmpty else { throw TranscriptionError.emptyResult }
            return Transcript(text: written, duration: 0.2)
        }

        func transcribe(audioFile: URL, context: RecognitionContext) async throws -> Transcript {
            try await transcribe(audio: [], context: context)
        }
    }
#endif
