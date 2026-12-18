import AppleSpeechEngine
import ArgumentParser
import Foundation
import Qwen3ASREngine
import SayingTypeCore
import WhisperKitEngine

/// Plays a recording to an engine at the speed it was spoken, and shows what the indicator
/// would have shown.
///
/// The preview cannot be checked by a test that has no microphone, and it cannot be judged
/// by eye from the app, where nobody can say afterwards how late a word was. This runs the
/// same `LivePreview` the app runs, against a file that is revealed a little at a time, and
/// prints when each text appeared against how much had been said by then. At the end of
/// the file it does what releasing the key does: cancels the preview, recognises the whole
/// recording, and reports how long that took, which is the wait a person feels.
struct Live: AsyncParsableCommand {
    static let configuration = CommandConfiguration(
        commandName: "live",
        abstract: "Play an audio file to the engine as if it were being spoken.",
        discussion: """
            Each line is one change to the preview: how many seconds of the recording had \
            been said, how many seconds later the text was on screen, and the text. \
            Run it with a release build; an unoptimised one is several times slower.
            """
    )

    @OptionGroup var options: PipelineOptions

    @Option(name: .long, help: "A WhisperKit model name, qwen3-asr, or apple-speech.")
    var model = WhisperKitEngine.defaultModel

    @Flag(name: .long, help: "Ask for no previews, to measure the wait after release alone.")
    var noPreview = false

    @Flag(name: .long, help: "Ask for previews even from an engine that does not offer them.")
    var force = false

    @Option(name: .long, help: "Seconds of new sound before the engine is asked again.")
    var every: Double?

    @Option(name: .long, help: "The longest stretch decoded afresh each time, in seconds.")
    var longestTail: Double?

    @Argument(help: "Path to a 16 kHz mono audio file.")
    var audioPath: String

    func run() async throws {
        let audioURL = URL(fileURLWithPath: audioPath)
        guard FileManager.default.fileExists(atPath: audioURL.path) else {
            throw ValidationError("no such file: \(audioPath)")
        }
        let samples = try Transcribe.samples(from: audioURL)
        let pipeline = try options.makePipeline()

        let engine: any TranscriptionEngine =
            if model == "apple-speech" {
                AppleSpeechEngine(language: "zh-TW")
            } else if Qwen3ASREngine.handles(model) {
                Qwen3ASREngine(model: model)
            } else {
                WhisperKitEngine(model: model)
            }
        let context = ContextEngine(
            dictionary: pipeline.resolver.dictionary,
            tokenBudget: engine.vocabularyTokenBudget
        ).makeContext(profile: options.profile)

        note("loading \(model)...")
        try await engine.prepare { _ in }

        let previewing = !noPreview && (engine.previewsWhileSpeaking || force)
        if !noPreview, !previewing {
            note("\(engine.identifier) does not offer previews; --force asks anyway")
        }
        var pace = LivePreview.Pace()
        if let every { pace.every = every }
        if let longestTail { pace.longestTail = longestTail }

        let playback = Playback(samples: samples)
        let log = PreviewLog()
        let preview = Task {
            guard previewing else { return }
            await LivePreview.run(
                engine: engine,
                context: context,
                pace: pace,
                recorded: { playback.recorded(from: $0) },
                show: { text in
                    let rendered = (try? pipeline.run(text).rendered) ?? text
                    log.record(rendered, heard: playback.lastAsked, shown: playback.elapsed)
                }
            )
        }

        if previewing { print("  said   later  text") }
        try await Task.sleep(for: .seconds(playback.duration))

        // The key is released.
        let released = ProcessInfo.processInfo.systemUptime
        preview.cancel()
        var final = ""
        do {
            let transcript = try await engine.transcribe(audio: samples, context: context)
            final = try pipeline.run(transcript.text).rendered
        } catch TranscriptionError.emptyResult {
            final = ""
        }
        let wait = ProcessInfo.processInfo.systemUptime - released
        await preview.value

        print(String(format: "released at %.2fs", playback.duration))
        print(String(format: "final after %.2fs: %@", wait, final.isEmpty ? "(nothing)" : final))
        if previewing { print(log.summary(final: final)) }
    }

    private func note(_ message: String) {
        FileHandle.standardError.write((message + "\n").data(using: .utf8)!)
    }
}

/// A recording that becomes available at the speed it was spoken, as a microphone's would.
private final class Playback: @unchecked Sendable {
    private let samples: [Float]
    private let started = ProcessInfo.processInfo.systemUptime
    private let lock = NSLock()
    private var asked = 0.0

    init(samples: [Float]) {
        self.samples = samples
    }

    var duration: Double { Double(samples.count) / 16_000 }

    /// Seconds since the recording began to play.
    var elapsed: Double { ProcessInfo.processInfo.systemUptime - started }

    /// How much of the recording had been said the last time anyone asked for it.
    var lastAsked: Double {
        lock.lock()
        defer { lock.unlock() }
        return asked
    }

    func recorded(from offset: Int) -> [Float] {
        let count = min(samples.count, Int(elapsed * 16_000))
        lock.lock()
        asked = Double(count) / 16_000
        lock.unlock()
        guard offset < count else { return [] }
        return Array(samples[offset..<count])
    }
}

/// Prints each preview as it arrives and keeps what is needed to sum them up.
private final class PreviewLog: @unchecked Sendable {
    private let lock = NSLock()
    private var delays: [Double] = []
    private var firstShown: Double?
    private var last = ""

    func record(_ text: String, heard: Double, shown: Double) {
        lock.lock()
        defer { lock.unlock() }
        delays.append(shown - heard)
        if firstShown == nil, !text.isEmpty { firstShown = shown }
        last = text
        print(String(format: "%6.2fs %+5.2fs  %@", heard, shown - heard, text))
    }

    func summary(final: String) -> String {
        lock.lock()
        defer { lock.unlock() }
        guard !delays.isEmpty else { return "no preview was shown" }
        let sorted = delays.sorted()
        let median = sorted[sorted.count / 2]
        let first = firstShown.map { String(format: "%.2fs", $0) } ?? "never"
        return String(
            format: "%d previews, the first words at %@, typically %.2fs behind, at worst %.2fs%@",
            delays.count, first, median, sorted[sorted.count - 1],
            last == final ? "; the last one was the final text" : "")
    }
}
