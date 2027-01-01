import AVFoundation
import AppleSpeechEngine
import ArgumentParser
import Foundation
import Qwen3ASREngine
import SayingTypeCore
import SayingTypePlatform
import WhisperKitEngine

/// Every command. `sayingtype` is this and nothing else.
public struct SayingType: AsyncParsableCommand {
    public init() {}

    public static let configuration = CommandConfiguration(
        commandName: "sayingtype",
        abstract: "SayingType for Traditional Chinese.",
        discussion: """
            The text pipeline runs without audio, so `correct` is the fastest way to see \
            what the dictionary and rules do to a sentence.
            """,
        version: SayingTypeCore.version,
        subcommands: [
            Correct.self, Transcribe.self, Live.self, Listen.self, Permissions_.self,
            ImportVocabulary.self, Teach.self, Words.self, BenchRecord.self, Bench.self,
        ]
    )
}

/// The commands the app runs when it is started with `--command`.
///
/// macOS gives speech recognition to an application that says why it wants it, and kills
/// a bare executable that asks. So the system's recogniser could be dictated with and
/// never measured: `bench`, `transcribe` and `live` all refused it. Started this way the
/// same commands run as the app, with what the app has been granted:
///
///     open -n -W --stdout out.txt --stderr err.txt build/SayingType.app \
///         --args --command bench --models apple-speech
///
/// **Only commands that read a file are here, and that is the point of the list.** The
/// app holds the microphone and Accessibility. A command that listened, started like
/// this, would lend the app's microphone to whatever program started it; these three are
/// given recordings their caller already has and can do nothing with the app's grants
/// but recognise them.
public struct FileCommands: AsyncParsableCommand {
    public init() {}

    public static let configuration = CommandConfiguration(
        commandName: "SayingType --command",
        abstract: "The commands that read a recording, run as the app.",
        subcommands: [Transcribe.self, Live.self, Bench.self]
    )

    /// What starts the app as a command and not as an app.
    public static let flag = "--command"

    /// The arguments for a command, or nil when the program was started as the app.
    ///
    /// The flag has to come first. Anywhere else it is somebody's text, or an argument
    /// the system added, and the app starts as it always does.
    public static func arguments(inLaunch launch: [String]) -> [String]? {
        guard launch.dropFirst().first == flag else { return nil }
        return Array(launch.dropFirst(2))
    }
}

/// Locates the `dictionary/` and `rules/` directories.
///
/// They live at the top level of the repository as user-facing configuration rather than
/// inside a SwiftPM target, so they are found by walking up from the working directory.
/// A command run as the app is started in no directory to speak of, and finds the copies
/// in the bundle's Resources; see Scripts/make-app.sh.
enum Configuration {
    static func directory(named name: String, override: String?) throws -> URL {
        if let override { return URL(fileURLWithPath: override) }
        var candidate = URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
        for _ in 0..<6 {
            let target = candidate.appendingPathComponent(name)
            if isDirectory(target) { return target }
            candidate = candidate.deletingLastPathComponent()
        }
        if let bundled = Bundle.main.resourceURL?.appendingPathComponent(name),
            isDirectory(bundled)
        {
            return bundled
        }
        throw ValidationError(
            "cannot find a \(name)/ directory above \(FileManager.default.currentDirectoryPath)")
    }

    private static func isDirectory(_ url: URL) -> Bool {
        var isDirectory: ObjCBool = false
        return FileManager.default.fileExists(atPath: url.path, isDirectory: &isDirectory)
            && isDirectory.boolValue
    }
}

struct PipelineOptions: ParsableArguments {
    @Option(name: .long, help: "raw, correct or polish.")
    var mode: String = "correct"

    @Option(
        name: .long, help: "Which rules profile to layer over default: writing, coding or chat.")
    var profile: String = "writing"

    // Comma separated rather than a repeated or space-separated list. With
    // `.upToNextOption` the list swallowed the positional text argument, so
    // `--dictionaries books "我昨天讀奧德賽"` loaded a dictionary named after the sentence
    // and then complained there was no text.
    @Option(
        name: .long,
        help: "Comma-separated dictionary names, in load order. Defaults to all of dictionary/."
    )
    var dictionaries: String = ""

    @Option(name: .long, help: "Path to the dictionary directory.")
    var dictionaryPath: String?

    @Option(name: .long, help: "Path to the rules directory.")
    var rulesPath: String?

    @Flag(name: .long, help: "Turn off pronunciation matching, including its suggestions.")
    var noPhonetic = false

    @Option(
        name: .long,
        help: """
            Path to your own dictionary directory, loaded last so it wins. Defaults to \
            ~/Library/Application Support/SayingType/dictionary.
            """
    )
    var userDictionaryPath: String?

    @Flag(name: .long, help: "Use only the shipped dictionaries, ignoring your own.")
    var noUserDictionary = false

    @Option(
        name: .long,
        help: """
            Path to your own rules directory, applied after the shipped rules. Defaults to \
            ~/Library/Application Support/SayingType/rules.
            """
    )
    var userRulesPath: String?

    @Flag(name: .long, help: "Use only the shipped rules, ignoring your own.")
    var noUserRules = false

    @Option(
        name: .long,
        help: """
            Switch on a shipped rule that is off until asked for, by its identifier. May be \
            given more than once. \(Rule.hesitationClause) drops a clause that is only a \
            hesitation sound, and \(Rule.hesitationInside) one inside a clause; \
            \(Rule.repeatedCharacter) writes a character said twice while thinking once, \
            and \(Rule.repeatedWord) a word; \
            \(Rule.finalFullStop) leaves the full stop off the end; \
            \(Rule.spokenDigits) writes four or more digits said one by one as figures.
            """
    )
    var enableRule: [String] = []

    /// The personal dictionary to merge last, if any.
    ///
    /// An explicit `--dictionaries` list asks for exactly those files, which is how an
    /// acceptance case is reproduced from the command line; adding whatever the person
    /// running it has collected would make the same command print different text on
    /// different machines. So the personal directory joins only the default, load-everything
    /// case, unless it is named outright.
    var userDictionaryDirectory: URL? {
        if noUserDictionary { return nil }
        if let userDictionaryPath { return URL(fileURLWithPath: userDictionaryPath) }
        return dictionaryNames.isEmpty ? UserLocations.dictionaryDirectory : nil
    }

    /// The personal rules to apply last, if any. They join on the same terms as the
    /// personal dictionary, and for the same reason.
    var userRuleDirectory: URL? {
        if noUserRules { return nil }
        if let userRulesPath { return URL(fileURLWithPath: userRulesPath) }
        return dictionaryNames.isEmpty ? UserLocations.rulesDirectory : nil
    }

    /// Splits the comma-separated list, tolerating spaces after commas.
    var dictionaryNames: [String] {
        dictionaries
            .split(separator: ",")
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
    }

    func makePipeline() throws -> Pipeline {
        guard let parsedMode = Mode(rawValue: mode) else {
            throw ValidationError(
                "mode must be one of: \(Mode.allCases.map(\.rawValue).joined(separator: ", "))")
        }
        let pipeline = try Pipeline.load(
            mode: parsedMode,
            profile: profile,
            dictionaries: dictionaryNames,
            dictionaryDirectory: Configuration.directory(
                named: "dictionary", override: dictionaryPath),
            ruleDirectory: Configuration.directory(named: "rules", override: rulesPath),
            userDictionaryDirectory: userDictionaryDirectory,
            userRuleDirectory: userRuleDirectory,
            enabledRules: enableRule,
            phonetics: !noPhonetic
        )
        // Said on standard error, so that what is printed as the result stays the result.
        for problem in pipeline.problems {
            FileHandle.standardError.write(
                "warning: left out your own \(problem)\n".data(using: .utf8)!)
        }
        return pipeline
    }
}

struct Correct: ParsableCommand {
    static let configuration = CommandConfiguration(
        abstract: "Run the text pipeline on a sentence, with no audio involved."
    )

    @OptionGroup var options: PipelineOptions

    @Flag(name: .long, help: "Show every change and the layer responsible.")
    var explain = false

    @Argument(help: "The text to correct. Reads standard input when omitted.")
    var text: String?

    func run() throws {
        let input = try text ?? readStandardInput()
        let pipeline = try options.makePipeline()
        let result = try pipeline.run(input)
        print(result.rendered)

        guard explain else { return }
        FileHandle.standardError.write("\n".data(using: .utf8)!)
        var any = false
        for segment in result.segments where segment.isChange {
            guard let edit = segment.edit else { continue }
            let source = edit.ruleID ?? edit.category ?? edit.layer.rawValue
            let written = segment.isRemoval ? "(removed)" : segment.text
            let line =
                "  \(edit.original) -> \(written)   [\(edit.layer.rawValue): \(source)]\n"
            FileHandle.standardError.write(line.data(using: .utf8)!)
            any = true
        }
        if !any {
            FileHandle.standardError.write("  nothing changed\n".data(using: .utf8)!)
        }
        for suggestion in result.suggestions {
            let line = "  suggestion: \(suggestion.proposed)   [not applied]\n"
            FileHandle.standardError.write(line.data(using: .utf8)!)
        }
    }

    private func readStandardInput() throws -> String {
        let data = FileHandle.standardInput.readDataToEndOfFile()
        guard let text = String(data: data, encoding: .utf8), !text.isEmpty else {
            throw ValidationError("no text given, and nothing on standard input")
        }
        return text.trimmingCharacters(in: .whitespacesAndNewlines)
    }
}

struct Transcribe: AsyncParsableCommand {
    static let configuration = CommandConfiguration(
        abstract: "Transcribe an audio file and run it through the pipeline."
    )

    @OptionGroup var options: PipelineOptions

    @Option(name: .long, help: "qwen3-asr, a WhisperKit model name, or apple-speech.")
    var model = Qwen3ASREngine.engineName

    @Flag(
        name: .long,
        help: "Send the recogniser no prompt: no dictionary terms, no style example."
    )
    var noVocabulary = false

    @Option(
        name: .long,
        help: """
            Decoder tokens of dictionary terms to send. Defaults to what the engine asks \
            for, which for Qwen3-ASR and for Whisper is none: terms bought nothing measurable.
            """
    )
    var vocabularyTokens: Int?

    @Flag(
        name: .long,
        help: "Load the file into samples and use the array API, exactly as the app does."
    )
    var viaSamples = false

    @Flag(name: .long, help: "Do not split long audio on detected silence.")
    var noChunking = false

    @Option(name: .long, help: "Retries at a higher sampling temperature. 0 is deterministic.")
    var fallbacks: Int = 0

    @Argument(help: "Path to a 16 kHz mono audio file.")
    var audioPath: String

    func run() async throws {
        let audioURL = URL(fileURLWithPath: audioPath)
        guard FileManager.default.fileExists(atPath: audioURL.path) else {
            throw ValidationError("no such file: \(audioPath)")
        }

        let pipeline = try options.makePipeline()

        let engine: any TranscriptionEngine =
            if model == "apple-speech" {
                AppleSpeechEngine(language: "zh-TW")
            } else if Qwen3ASREngine.handles(model) {
                Qwen3ASREngine(model: model)
            } else {
                WhisperKitEngine(
                    model: model,
                    usesVoiceActivityChunking: !noChunking,
                    temperatureFallbackCount: fallbacks
                )
            }

        // The Context Engine chooses which dictionary terms are worth decoder prompt tokens,
        // within what the engine says it can afford.
        let context =
            noVocabulary
            ? RecognitionContext(language: "zh", profile: options.profile)
            : ContextEngine(
                dictionary: pipeline.resolver.dictionary,
                tokenBudget: vocabularyTokens ?? engine.vocabularyTokenBudget
            ).makeContext(profile: options.profile)
        note("loading \(model)...")
        let loadStarted = ProcessInfo.processInfo.systemUptime
        try await engine.prepare { _ in }
        note(String(format: "ready in %.1fs", ProcessInfo.processInfo.systemUptime - loadStarted))

        if !context.vocabulary.isEmpty {
            note("biasing with \(context.vocabulary.count) dictionary terms")
        }

        // The app records into memory and never writes a file, so it calls the array API.
        // Being able to exercise that same path from here is what makes a report of
        // "it works from a file but not when I speak" diagnosable.
        let transcript =
            viaSamples
            ? try await engine.transcribe(
                audio: try Transcribe.samples(from: audioURL), context: context)
            : try await engine.transcribe(audioFile: audioURL, context: context)
        note(String(format: "recognised in %.2fs", transcript.duration))
        note("asr: \(transcript.text)")

        let result = try pipeline.run(transcript.text)
        print(result.rendered)

        for segment in result.segments where segment.isChange {
            guard let edit = segment.edit else { continue }
            let source = edit.ruleID ?? edit.category ?? edit.layer.rawValue
            let written = segment.isRemoval ? "(removed)" : segment.text
            note("  \(edit.original) -> \(written)   [\(edit.layer.rawValue): \(source)]")
        }
    }

    /// Reads a 16 kHz mono WAV into the sample array the engine's array API takes.
    static func samples(from url: URL) throws -> [Float] {
        let file = try AVAudioFile(forReading: url)
        guard
            let buffer = AVAudioPCMBuffer(
                pcmFormat: file.processingFormat,
                frameCapacity: AVAudioFrameCount(file.length)
            )
        else { throw ValidationError("cannot read \(url.lastPathComponent)") }
        try file.read(into: buffer)
        guard let channel = buffer.floatChannelData?[0] else {
            throw ValidationError("\(url.lastPathComponent) has no float channel")
        }
        return Array(UnsafeBufferPointer(start: channel, count: Int(buffer.frameLength)))
    }

    private func note(_ message: String) {
        FileHandle.standardError.write((message + "\n").data(using: .utf8)!)
    }
}

struct Permissions_: ParsableCommand {
    static let configuration = CommandConfiguration(
        commandName: "permissions",
        abstract: "Report which system permissions are granted, and what each one is for."
    )

    func run() throws {
        print(Permissions.report())
        let missing = Permissions.missing
        guard !missing.isEmpty else {
            print("\nEverything SayingType needs is granted.")
            return
        }
        print("")
        for permission in missing {
            print("\(permission.title): \(permission.consequence)")
            if let url = permission.settingsURL {
                print("  \(url.absoluteString)")
            }
        }
    }
}

struct Listen: AsyncParsableCommand {
    static let configuration = CommandConfiguration(
        abstract: "Record from the microphone, then transcribe and correct what was said.",
        discussion: """
            This is the dictation path without the hotkey or the cursor insertion: it \
            records for a fixed number of seconds rather than while a key is held, and \
            prints the result rather than typing it.
            """
    )

    @OptionGroup var options: PipelineOptions

    @Option(name: .long, help: "How long to record, in seconds.")
    var seconds: Double = 5

    @Option(name: .long, help: "WhisperKit model name.")
    var model = WhisperKitEngine.defaultModel

    @Flag(name: .long, help: "Do not bias the decoder with dictionary terms.")
    var noVocabulary = false

    @Option(name: .long, help: "Also write the captured audio to this path, as 16 kHz WAV.")
    var saveAudio: String?

    func run() async throws {
        if Permissions.state(of: .microphone) != .granted {
            let granted = await Permissions.requestMicrophone()
            guard granted else {
                throw ValidationError(
                    "microphone access was refused. Run `sayingtype permissions` for details.")
            }
        }

        let pipeline = try options.makePipeline()

        // Load the model first. It takes tens of seconds cold, and making the user speak
        // into a microphone that is not listening yet would be a poor way to find that out.
        let engine = WhisperKitEngine(model: model)
        let context =
            noVocabulary
            ? RecognitionContext(language: "zh", profile: options.profile)
            : ContextEngine(
                dictionary: pipeline.resolver.dictionary,
                tokenBudget: engine.vocabularyTokenBudget
            ).makeContext(profile: options.profile)
        note("loading \(model)...")
        try await engine.prepare { _ in }

        let recorder = AudioRecorder()
        note("recording for \(seconds)s, speak now")
        try recorder.start()

        let deadline = ProcessInfo.processInfo.systemUptime + seconds
        var lastReport = 0.0
        while ProcessInfo.processInfo.systemUptime < deadline {
            try await Task.sleep(for: .milliseconds(100))
            let elapsed = seconds - (deadline - ProcessInfo.processInfo.systemUptime)
            if elapsed - lastReport >= 1 {
                lastReport = elapsed
                note(String(format: "  %.0fs  peak %.3f", elapsed, recorder.recentPeak()))
            }
        }

        let samples = recorder.stop()
        note(
            String(
                format: "captured %.2fs (%d samples), %d dropped",
                Double(samples.count) / AudioRecorder.sampleRate,
                samples.count, recorder.dropped))
        guard !samples.isEmpty else {
            throw ValidationError("no audio was captured")
        }
        if let path = saveAudio {
            try AudioRecorder.writeWAV(samples, to: URL(fileURLWithPath: path))
            note("wrote \(path)")
        }

        let transcript = try await engine.transcribe(audio: samples, context: context)
        note("asr: \(transcript.text)")

        let result = try pipeline.run(transcript.text)
        print(result.rendered)
        for segment in result.segments where segment.isChange {
            guard let edit = segment.edit else { continue }
            let source = edit.ruleID ?? edit.category ?? edit.layer.rawValue
            let written = segment.isRemoval ? "(removed)" : segment.text
            note("  \(edit.original) -> \(written)   [\(edit.layer.rawValue): \(source)]")
        }
    }

    private func note(_ message: String) {
        FileHandle.standardError.write((message + "\n").data(using: .utf8)!)
    }
}
