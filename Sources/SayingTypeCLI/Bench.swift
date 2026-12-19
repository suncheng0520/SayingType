import AVFoundation
import AppleSpeechEngine
import ArgumentParser
import Foundation
import Qwen3ASREngine
import SayingTypeCore
import SayingTypePlatform
import WhisperKitEngine

/// One recording and the sentence that was read for it.
struct BenchSample {
    var stem: String
    var audio: URL
    var reference: String

    /// Every `NNN.wav` in the directory that has an `NNN.txt` beside it.
    ///
    /// The sentence is kept beside the recording rather than looked up in the script by line
    /// number, so editing the script later cannot silently pair a recording with a sentence
    /// that was never read for it.
    static func load(from directory: URL) throws -> [BenchSample] {
        let contents =
            (try? FileManager.default.contentsOfDirectory(
                at: directory, includingPropertiesForKeys: nil)) ?? []
        return
            try contents
            .filter { $0.pathExtension == "wav" }
            .sorted { $0.lastPathComponent < $1.lastPathComponent }
            .compactMap { audio in
                let text = audio.deletingPathExtension().appendingPathExtension("txt")
                guard FileManager.default.fileExists(atPath: text.path) else { return nil }
                let reference = try String(contentsOf: text, encoding: .utf8)
                    .trimmingCharacters(in: .whitespacesAndNewlines)
                guard !reference.isEmpty else { return nil }
                return BenchSample(
                    stem: audio.deletingPathExtension().lastPathComponent,
                    audio: audio,
                    reference: reference)
            }
    }
}

struct BenchRecord: AsyncParsableCommand {
    static let configuration = CommandConfiguration(
        commandName: "bench-record",
        abstract: "Record yourself reading a list of sentences, to compare engines against.",
        discussion: """
            Reads sentences from a text file, one per line, and records you saying each one. \
            Lines that are blank or start with # are skipped. Each recording is saved with \
            its sentence beside it, in your own data directory and never in the repository.

            Sentences already recorded are skipped, so the session can be stopped and \
            resumed. Edit a sentence and it is asked for again.
            """
    )

    @Option(name: .long, help: "Where recordings go. Defaults to your own bench directory.")
    var directory: String?

    @Option(name: .long, help: "The sentences to read. Defaults to sentences.txt in there.")
    var script: String?

    @Flag(name: .long, help: "Record every sentence again, including ones already done.")
    var redo = false

    func run() async throws {
        let folder = directory.map { URL(fileURLWithPath: $0) } ?? UserLocations.benchmarkDirectory
        let scriptURL =
            script.map { URL(fileURLWithPath: $0) }
            ?? folder.appendingPathComponent("sentences.txt")
        guard FileManager.default.fileExists(atPath: scriptURL.path) else {
            throw ValidationError(
                """
                no sentences to read at \(scriptURL.path)
                Create it with one sentence per line: things you would really dictate.
                """)
        }
        let sentences = try String(contentsOf: scriptURL, encoding: .utf8)
            .split(separator: "\n")
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty && !$0.hasPrefix("#") }
        guard !sentences.isEmpty else {
            throw ValidationError("\(scriptURL.path) has no sentences in it")
        }

        if Permissions.state(of: .microphone) != .granted {
            guard await Permissions.requestMicrophone() else {
                throw ValidationError(
                    "microphone access was refused. Run `sayingtype permissions` for details.")
            }
        }
        if directory == nil {
            try createPrivateDirectory(UserLocations.root)
            try createPrivateDirectory(folder)
        } else {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        }

        print("共 \(sentences.count) 句。用平常聽寫的方式念，不用刻意放慢。\n")
        var recorded = 0
        for (index, sentence) in sentences.enumerated() {
            let stem = String(format: "%03d", index + 1)
            let audioURL = folder.appendingPathComponent("\(stem).wav")
            let textURL = folder.appendingPathComponent("\(stem).txt")

            let previous = try? String(contentsOf: textURL, encoding: .utf8)
                .trimmingCharacters(in: .whitespacesAndNewlines)
            let alreadyDone =
                FileManager.default.fileExists(atPath: audioURL.path) && previous == sentence
            if alreadyDone && !redo { continue }

            print("[\(index + 1)/\(sentences.count)]  \(sentence)")
            if previous != nil && previous != sentence {
                print("  （這一句的文字改過，需要重錄）")
            }

            var keep = false
            while !keep {
                print("  Enter 開始錄音・s 跳過・q 結束 > ", terminator: "")
                let answer = (readLine() ?? "q").lowercased()
                if answer == "q" {
                    print("\n這次錄了 \(recorded) 句。再執行一次會從沒錄的地方繼續。")
                    return
                }
                if answer == "s" { break }

                let recorder = AudioRecorder()
                try recorder.start()
                print("  ● 錄音中，念完按 Enter > ", terminator: "")
                _ = readLine()
                let samples = recorder.stop()

                let seconds = Double(samples.count) / AudioRecorder.sampleRate
                let peak = samples.reduce(Float(0)) { max($0, abs($1)) }
                print(String(format: "  %.1f 秒，音量峰值 %.2f", seconds, peak))
                if seconds < 0.5 || peak < 0.02 {
                    print("  幾乎沒有錄到聲音，請再錄一次。")
                    continue
                }

                print("  Enter 保留・r 重錄 > ", terminator: "")
                if (readLine() ?? "").lowercased() == "r" { continue }

                try AudioRecorder.writeWAV(samples, to: audioURL)
                try sentence.write(to: textURL, atomically: true, encoding: .utf8)
                recorded += 1
                keep = true
            }
            print("")
        }
        let total = try BenchSample.load(from: folder).count
        print("完成。這次錄了 \(recorded) 句，資料夾裡共有 \(total) 句可以評分：")
        print("  \(folder.path)")
        print("接著執行 `sayingtype bench` 比較各個引擎。")
    }
}

struct Bench: AsyncParsableCommand {
    static let configuration = CommandConfiguration(
        abstract: "Compare recognition engines on your own recordings: errors and speed.",
        discussion: """
            Runs every recording made by `bench-record` through each engine, exactly as the \
            app would, and reports how many characters each got wrong and how long it took.

            Two error rates are shown. "recognised" is what the engine heard, after script \
            conversion only. "corrected" is what would have been typed, after your dictionary \
            and the rules. The gap between them is what the dictionary is earning.
            """
    )

    @OptionGroup var options: PipelineOptions

    @Option(name: .long, help: "Where the recordings are. Defaults to your own bench directory.")
    var directory: String?

    @Option(
        name: .long,
        help: "Comma-separated engines: WhisperKit model names, qwen3-asr, or apple-speech."
    )
    var models = "\(Qwen3ASREngine.engineName),\(WhisperKitEngine.defaultModel)"

    @Flag(
        name: .long,
        help: "Send the recogniser no prompt: no dictionary terms, no style example."
    )
    var noVocabulary = false

    @Option(
        name: .long,
        help: """
            Decoder tokens of dictionary terms to send. Defaults to what each engine asks \
            for, which for Whisper is none: each term costs time on every sentence.
            """
    )
    var vocabularyTokens: Int?

    @Flag(name: .long, help: "Print every sentence an engine did not get exactly right.")
    var details = false

    private struct Row {
        var model: String
        var loadSeconds: Double
        var recognised = CharacterErrorRate.Score(edits: 0, referenceLength: 0)
        var corrected = CharacterErrorRate.Score(edits: 0, referenceLength: 0)
        var exact = 0
        var latencies: [Double] = []
        var audioSeconds = 0.0
        var misses: [(stem: String, reference: String, heard: String, typed: String)] = []
        var failure: String?
    }

    func run() async throws {
        let folder = directory.map { URL(fileURLWithPath: $0) } ?? UserLocations.benchmarkDirectory
        let samples = try BenchSample.load(from: folder)
        guard !samples.isEmpty else {
            throw ValidationError(
                """
                no recordings in \(folder.path)
                Record some first with `sayingtype bench-record`.
                """)
        }
        // Read once, so no engine is timed on disk access the others were spared.
        let audio = try samples.map { try Transcribe.samples(from: $0.audio) }

        let pipeline = try options.makePipeline()
        let rawPipeline = Pipeline(
            mode: .raw, resolver: pipeline.resolver, ruleEngine: pipeline.ruleEngine)
        let names = models.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }
        note("\(samples.count) recordings")

        var rows: [Row] = []
        for name in names where !name.isEmpty {
            note("\n\(name): loading...")
            let engine: any TranscriptionEngine =
                if name == "apple-speech" {
                    AppleSpeechEngine(language: "zh-TW")
                } else if Qwen3ASREngine.handles(name) {
                    Qwen3ASREngine(model: name)
                } else {
                    WhisperKitEngine(model: name)
                }
            // Each engine gets the vocabulary it asks for, as it would in the app, unless
            // a budget was given to compare them on equal terms.
            let context =
                noVocabulary
                ? RecognitionContext(language: "zh", profile: options.profile)
                : ContextEngine(
                    dictionary: pipeline.resolver.dictionary,
                    tokenBudget: vocabularyTokens ?? engine.vocabularyTokenBudget
                ).makeContext(profile: options.profile)
            note("  \(context.vocabulary.count) dictionary terms in the prompt")
            let loadStarted = ProcessInfo.processInfo.systemUptime
            do {
                try await engine.prepare { _ in }
            } catch {
                // One engine that cannot load must not cost the comparison of the others.
                rows.append(Row(model: name, loadSeconds: 0, failure: "\(error)"))
                note("  could not load: \(error)")
                continue
            }
            var row = Row(
                model: name, loadSeconds: ProcessInfo.processInfo.systemUptime - loadStarted)

            // The app loads the model once and keeps it, so what a person feels is the
            // second sentence onwards. The first call after a load pays one-off costs that
            // would otherwise be charged to whichever recording happened to come first.
            _ = try? await engine.transcribe(audio: audio[0], context: context)

            for (sample, signal) in zip(samples, audio) {
                let started = ProcessInfo.processInfo.systemUptime
                let heard: String
                do {
                    heard = try await engine.transcribe(audio: signal, context: context).text
                } catch {
                    // Nothing recognised is every character wrong, not a sentence to leave
                    // out: leaving it out would flatter the engine that failed.
                    heard = ""
                }
                row.latencies.append(ProcessInfo.processInfo.systemUptime - started)
                row.audioSeconds += Double(signal.count) / AudioRecorder.sampleRate

                let recognised = try rawPipeline.run(heard).rendered
                let typed = try pipeline.run(heard).rendered
                let recognisedScore = CharacterErrorRate.score(
                    reference: sample.reference, hypothesis: recognised)
                let correctedScore = CharacterErrorRate.score(
                    reference: sample.reference, hypothesis: typed)
                row.recognised = row.recognised + recognisedScore
                row.corrected = row.corrected + correctedScore
                if correctedScore.edits == 0 {
                    row.exact += 1
                } else {
                    row.misses.append((sample.stem, sample.reference, recognised, typed))
                }
                note(
                    String(
                        format: "  %@  %.2fs  %d wrong", sample.stem, row.latencies.last ?? 0,
                        correctedScore.edits))
            }
            rows.append(row)
        }

        print("")
        print(Self.table(rows, sampleCount: samples.count))
        if details {
            for row in rows where !row.misses.isEmpty {
                print("\n\(row.model)")
                for miss in row.misses {
                    print("  \(miss.stem)  said:  \(miss.reference)")
                    print("       heard: \(miss.heard)")
                    if miss.typed != miss.heard { print("       typed: \(miss.typed)") }
                }
            }
        }
    }

    private static func table(_ rows: [Row], sampleCount: Int) -> String {
        let header = [
            "engine", "load", "recognised", "corrected", "exact", "median", "slowest", "speed",
        ]
        var lines: [[String]] = [header]
        for row in rows where row.failure == nil {
            let sorted = row.latencies.sorted()
            let median = sorted.isEmpty ? 0 : sorted[sorted.count / 2]
            let total = row.latencies.reduce(0, +)
            lines.append([
                row.model,
                String(format: "%.1fs", row.loadSeconds),
                String(format: "%.1f%%", row.recognised.rate * 100),
                String(format: "%.1f%%", row.corrected.rate * 100),
                "\(row.exact)/\(sampleCount)",
                String(format: "%.2fs", median),
                String(format: "%.2fs", sorted.last ?? 0),
                total > 0 ? String(format: "%.0fx", row.audioSeconds / total) : "",
            ])
        }
        let widths = header.indices.map { column in
            lines.map { $0[column].count }.max() ?? 0
        }
        let rendered = lines.map { line in
            line.enumerated()
                .map {
                    $0.element.padding(toLength: widths[$0.offset], withPad: " ", startingAt: 0)
                }
                .joined(separator: "  ")
                .trimmingCharacters(in: .whitespaces)
        }
        let failures = rows.compactMap { row in
            row.failure.map { "\(row.model) could not be loaded: \($0)" }
        }
        return
            (rendered + (failures.isEmpty ? [] : [""] + failures)
            + [
                "",
                "recognised / corrected: characters wrong, before and after your dictionary.",
                "exact: sentences that came out with no wrong character.",
                "median / slowest: seconds from the end of speech to text, model already loaded.",
                "speed: seconds of speech recognised per second.",
            ]).joined(separator: "\n")
    }

    private func note(_ message: String) {
        FileHandle.standardError.write((message + "\n").data(using: .utf8)!)
    }
}
