import AVFoundation
import AppleSpeechEngine
import Observation
import SayingTypeCore
import SayingTypePhone
import UIKit
import os

/// What the phone app is doing, for its one screen to show, and what joins the button to
/// the microphone, the engine and the text pipeline.
///
/// What a tap means is `PhoneDictation`'s to say, and what is done to the text is
/// `Pipeline`'s, the same one the Mac runs with the same dictionary and rules. This only
/// carries out what they decide.
///
/// **Nothing here leaves the phone, and nothing is written to disk unasked.** The sound is
/// held in memory and dropped when it has been recognised; the sentences are a list in
/// memory, gone when the app is; the log has counts, kinds and codes and never a word.
/// The one thing written is the sentence a person hands to the keyboard, by pressing the
/// button that says so; see `HandoffStore`.
@MainActor
@Observable
final class DictationModel {

    enum EngineStatus: Equatable {
        case preparing
        case ready
        case unavailable(String)
    }

    /// One recognised sentence, as the screen shows it.
    struct Sentence: Equatable, Identifiable {
        let id: Int
        /// What the pipeline made of it, which is what is copied and handed over.
        let text: String
        /// What the engine wrote.
        let recognised: String
        /// How long the recording was, and how long the engine took, in seconds.
        let recorded: TimeInterval
        let took: TimeInterval
    }

    private static let log = Logger(subsystem: "dev.sayingtype.SayingType", category: "phone")
    /// A recording shorter than this is a slip of the thumb and not speech.
    private static let shortest: TimeInterval = 0.3
    private static let capacity = 100

    private(set) var dictation = PhoneDictation()
    private(set) var engineStatus: EngineStatus = .preparing
    /// The loudest recent sample, 0 to 1, while listening.
    private(set) var level: Float = 0
    private(set) var elapsed: TimeInterval = 0
    /// One line about the recording: why it did not begin, or how it ended.
    private(set) var remark: String?
    /// One line about the last button pressed on a sentence.
    private(set) var note: String?
    /// Newest first.
    private(set) var sentences: [Sentence] = []
    /// Why the text is not being corrected, when it is not.
    private(set) var pipelineProblem: String?
    /// The folder shared with the keyboard, or nil when this build has none.
    let sharedFolder = SharedContainer.directory()

    @ObservationIgnored private let recorder = PhoneRecorder()
    @ObservationIgnored private let engine: any TranscriptionEngine = AppleSpeechEngine(
        language: "zh-TW")
    @ObservationIgnored private var pipeline: Pipeline?
    @ObservationIgnored private var ticker: Timer?
    @ObservationIgnored private var listeningSince: TimeInterval = 0
    @ObservationIgnored private var hasStarted = false
    @ObservationIgnored private var nextID = 1
    @ObservationIgnored private var absence = Absence()
    /// A recording the engine could not finish while the app was away, for its return.
    /// In memory, like every other: if the app is ended meanwhile it is lost.
    @ObservationIgnored private var kept: [Float]?
    @ObservationIgnored private var backgroundTime = UIBackgroundTaskIdentifier.invalid
    @ObservationIgnored private let tapFeel = UIImpactFeedbackGenerator(style: .medium)

    var limit: TimeInterval { PhoneDictation.usualLimit }

    // MARK: - Launch

    func start() async {
        guard !hasStarted else { return }
        hasStarted = true
        loadPipeline()
        watchForInterruptions()
        if let demo = Demo.text {
            // Drawn for a photograph: the system is asked nothing.
            show(recognised: demo, recorded: 0, took: 0)
            engineStatus = .ready
            if Demo.handsOver, let sentence = sentences.first { handToKeyboard(sentence) }
            return
        }
        do {
            try await engine.prepare { _ in }
            engineStatus = .ready
            Self.log.notice("the built-in recogniser is ready, on the device")
        } catch {
            engineStatus = .unavailable(Self.reason(for: error))
            Self.log.error(
                "the recogniser is not available: \(Self.kind(of: error), privacy: .public)")
        }
    }

    private func loadPipeline() {
        guard let dictionary = Bundle.main.url(forResource: "dictionary", withExtension: nil),
            let rules = Bundle.main.url(forResource: "rules", withExtension: nil)
        else {
            pipelineProblem = "app 裡找不到字典和規則，辨識出來的文字不會校正。"
            Self.log.error("the shipped dictionary or rules are not in the bundle")
            return
        }
        do {
            let loaded = try Pipeline.load(
                mode: .correct,
                profile: "writing",
                dictionaries: [],
                dictionaryDirectory: dictionary,
                ruleDirectory: rules,
                userDictionaryDirectory: UserLocations.dictionaryDirectory,
                userRuleDirectory: UserLocations.rulesDirectory
            )
            pipeline = loaded
            if let problem = loaded.problems.first {
                pipelineProblem = "\(problem.kind.rawValue)/\(problem.file) 讀不進來，先略過它。"
            }
            if PhraseTable.shipped == nil {
                Self.log.error(
                    "the phrase table is not in the bundle; conversion is the system's alone")
            }
        } catch {
            pipelineProblem = "字典或規則讀不進來，辨識出來的文字不會校正。"
            Self.log.error("the pipeline did not load: \(Self.kind(of: error), privacy: .public)")
        }
    }

    // MARK: - The button

    func tap() {
        tapFeel.prepare()
        apply(dictation.tap(engineIsReady: engineStatus == .ready))
    }

    /// The app is no longer on the screen. Without a reason the system accepts for
    /// listening in the background, the microphone goes with it; what was heard is
    /// recognised, and `Absence` says what is done if the engine is stopped as well.
    func leftTheScreen() {
        absence.left(
            sentenceInHand: dictation.phase == .listening || dictation.phase == .recognising)
        apply(dictation.interrupted())
    }

    /// The app is on the screen again.
    func returnedToScreen() {
        absence.returned()
        guard let samples = kept else { return }
        kept = nil
        Self.log.notice("back on the screen; recognising again what was kept")
        Task { await self.recognise(samples, isSecondAttempt: true) }
    }

    private func apply(_ effects: [PhoneDictation.Effect]) {
        for effect in effects {
            switch effect {
            case .openMicrophone(let take):
                remark = nil
                note = nil
                absence.sentenceBegan()
                Task { await self.openMicrophone(take: take) }
            case .discardRecording:
                stopClock()
                Self.log.notice("a recording ended before anything was heard")
                // Only an opening can be discarded, and it is still the one counted.
                let take = dictation.take
                Task { await self.recorder.giveUp(take: take) }
            case .finishRecording:
                stopClock()
                tapFeel.impactOccurred()
                // If the app is leaving the screen, time to finish this sentence first.
                askForBackgroundTime()
                Task {
                    let samples = await self.recorder.finish()
                    await self.recognise(samples)
                }
            case .say(let remark):
                self.remark = Self.words(for: remark, limit: limit)
            }
        }
    }

    private func openMicrophone(take: Int) async {
        let asked = ProcessInfo.processInfo.systemUptime
        var opened = true
        do {
            try await recorder.begin(take: take)
        } catch PhoneRecorder.Refusal.givenUp {
            return
        } catch {
            opened = false
            let kind = (error as? PhoneRecorder.Refusal)?.kind ?? "an unknown error"
            Self.log.error("the microphone did not open: \(kind, privacy: .public)")
            if error as? PhoneRecorder.Refusal == .notPermitted {
                // Said here, because the remark for a refusal cannot know which it was.
                apply(dictation.microphoneAnswered(take: take, opened: false))
                if dictation.phase == .idle {
                    remark = "還沒允許使用麥克風。到「設定」→ SayingType 打開麥克風。"
                }
                return
            }
        }
        apply(dictation.microphoneAnswered(take: take, opened: opened))
        guard opened else { return }
        guard dictation.phase == .listening, dictation.take == take else {
            // Given up while the answer was on its way here.
            await recorder.giveUp(take: take)
            return
        }
        let waited = Int((ProcessInfo.processInfo.systemUptime - asked) * 1000)
        Self.log.notice("listening \(waited) ms after the tap")
        tapFeel.impactOccurred()
        startClock()
    }

    private func startClock() {
        listeningSince = ProcessInfo.processInfo.systemUptime
        elapsed = 0
        level = 0
        // A person speaking does not touch the glass, and a phone that locks itself
        // after half a minute would end the recording there.
        UIApplication.shared.isIdleTimerDisabled = true
        ticker = Timer.scheduledTimer(withTimeInterval: 0.05, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self, self.dictation.phase == .listening else { return }
                self.level = self.recorder.recentPeak()
                self.elapsed = ProcessInfo.processInfo.systemUptime - self.listeningSince
                if self.elapsed >= self.limit {
                    Self.log.notice("the recording reached its limit")
                    self.apply(self.dictation.limitReached())
                }
            }
        }
    }

    private func stopClock() {
        ticker?.invalidate()
        ticker = nil
        level = 0
        UIApplication.shared.isIdleTimerDisabled = false
    }

    // MARK: - Recognition

    private func recognise(_ samples: [Float], isSecondAttempt: Bool = false) async {
        let recorded = Double(samples.count) / 16_000
        guard recorded >= Self.shortest else {
            Self.log.notice("a recording was too short to be speech")
            if remark == nil { remark = "錄音太短，沒有送去辨識。" }
            sentenceEnded()
            return
        }
        do {
            let vocabulary = pipeline?.resolver.dictionary
            let context =
                vocabulary.map {
                    ContextEngine(dictionary: $0, tokenBudget: engine.vocabularyTokenBudget)
                        .makeContext(profile: "writing", appBundleID: nil)
                } ?? RecognitionContext(language: "zh-TW")
            let transcript = try await engine.transcribe(audio: samples, context: context)
            let seconds = String(format: "%.1f", recorded)
            let took = String(format: "%.2f", transcript.duration)
            Self.log.notice(
                "recognised \(seconds, privacy: .public) s in \(took, privacy: .public) s")
            show(recognised: transcript.text, recorded: recorded, took: transcript.duration)
        } catch TranscriptionError.emptyResult {
            let peak = samples.reduce(Float(0)) { max($0, abs($1)) }
            let loudest = String(format: "%.4f", peak)
            Self.log.notice("nothing was heard, peak \(loudest, privacy: .public)")
            if remark == nil { remark = "沒有聽到內容。" }
        } catch {
            let kind = Self.kind(of: error)
            switch absence.afterFailure(isSecondAttempt: isSecondAttempt) {
            case .tryAgainNow:
                Self.log.notice(
                    "failed after the app had been away (\(kind, privacy: .public)); trying again")
                await recognise(samples, isSecondAttempt: true)
                return
            case .keepForReturn:
                // Still recognising, as far as the button is concerned, until it is back.
                kept = samples
                endBackgroundTime()
                Self.log.notice(
                    "failed while the app was away (\(kind, privacy: .public)); kept for its return"
                )
                return
            case .believeIt:
                Self.log.error("recognition failed: \(kind, privacy: .public)")
                remark = "辨識失敗：\(Self.reason(for: error))"
            }
        }
        sentenceEnded()
    }

    /// The sentence is done with, whatever became of it, and the button answers again.
    private func sentenceEnded() {
        absence.sentenceEnded()
        dictation.recognitionEnded()
        endBackgroundTime()
    }

    /// Asks the system for a little time after the app has left the screen, to finish
    /// the sentence in hand. It gives about half a minute and may give less.
    private func askForBackgroundTime() {
        guard backgroundTime == .invalid else { return }
        backgroundTime = UIApplication.shared.beginBackgroundTask(withName: "recognising") {
            [weak self] in
            // Out of time. The system stops the app here; `Absence` has the rest.
            MainActor.assumeIsolated { self?.endBackgroundTime() }
        }
    }

    private func endBackgroundTime() {
        guard backgroundTime != .invalid else { return }
        UIApplication.shared.endBackgroundTask(backgroundTime)
        backgroundTime = .invalid
    }

    /// Puts what the engine wrote through the pipeline and onto the screen.
    private func show(recognised: String, recorded: TimeInterval, took: TimeInterval) {
        var text = recognised
        if let pipeline {
            do {
                text = try pipeline.run(recognised).rendered
            } catch {
                // What was said is shown as it was heard, and not lost to a rule.
                Self.log.error("the pipeline failed: \(Self.kind(of: error), privacy: .public)")
            }
        }
        guard !text.allSatisfy(\.isWhitespace) else {
            if remark == nil { remark = "沒有聽到內容。" }
            return
        }
        sentences.insert(
            Sentence(
                id: nextID, text: text, recognised: recognised, recorded: recorded, took: took),
            at: 0)
        nextID += 1
        if sentences.count > Self.capacity { sentences.removeLast() }
    }

    // MARK: - What is done with a sentence

    func copy(_ sentence: Sentence) {
        UIPasteboard.general.string = sentence.text
        note = "已複製。"
    }

    /// Leaves the sentence where the keyboard can take it. The one place dictated text is
    /// written to disk, and only because this button was pressed.
    func handToKeyboard(_ sentence: Sentence) {
        guard let sharedFolder else {
            note = "這個版本沒有和鍵盤共用的資料夾，交不過去。"
            return
        }
        do {
            try HandoffStore(directory: sharedFolder).leave(sentence.text)
            let minutes = Int(HandoffStore.longestWait / 60)
            note = "已交給鍵盤。\(minutes) 分鐘內在 SayingType 鍵盤上按「貼上剛才那句」。"
            Self.log.notice("a sentence was left for the keyboard")
        } catch {
            note = "交給鍵盤時出錯，沒有交過去。"
            Self.log.error("the handoff was not written: \(Self.kind(of: error), privacy: .public)")
        }
    }

    func clear() {
        sentences.removeAll()
        note = nil
        if let sharedFolder { HandoffStore(directory: sharedFolder).clear() }
    }

    // MARK: - Interruptions

    private func watchForInterruptions() {
        NotificationCenter.default.addObserver(
            forName: AVAudioSession.interruptionNotification, object: nil, queue: .main
        ) { [weak self] notification in
            let raw = notification.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt
            guard raw == AVAudioSession.InterruptionType.began.rawValue else { return }
            MainActor.assumeIsolated {
                guard let self else { return }
                Self.log.notice("the audio session was interrupted")
                self.apply(self.dictation.interrupted())
            }
        }
        // Headphones put on or taken off: the audio engine stops by itself and says so.
        // The recording ends there with what was heard, where the Mac goes on with the
        // new device; a clock that went on counting over a microphone nobody was reading
        // would be worse than either.
        NotificationCenter.default.addObserver(
            forName: .AVAudioEngineConfigurationChange, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self, self.dictation.phase == .listening else { return }
                Task {
                    guard await !self.recorder.isListening(), self.dictation.phase == .listening
                    else { return }
                    Self.log.notice("the way in changed and the microphone stopped")
                    self.apply(self.dictation.interrupted())
                }
            }
        }
    }

    // MARK: - Words

    private static func words(for remark: PhoneDictation.Remark, limit: TimeInterval) -> String {
        switch remark {
        case .engineNotReady: "語音辨識還沒準備好。"
        case .microphoneRefused: "麥克風打不開，請再按一次。"
        case .limitReached:
            "已到 \(Int(limit / 60)) 分鐘上限，前面說的會辨識出來，之後說的沒有錄到。"
        case .interrupted: "錄音被打斷了，已經說的會辨識出來。"
        }
    }

    /// Why the engine cannot be used, for a person. The engine's own words are about the
    /// Mac, so they are said again here for a phone.
    private static func reason(for error: any Error) -> String {
        switch error as? AppleSpeechEngine.EngineError {
        case .notAuthorised:
            "還沒允許語音辨識。到「設定」→ SayingType 打開語音辨識。"
        case .unsupportedLanguage:
            "這支手機沒有中文（台灣）的語音辨識。"
        case .onDeviceUnavailable:
            "這支手機現在只能把聲音送到 Apple 才認得中文，SayingType 不這麼做。"
                + "可能要先到「設定」→「一般」→「鍵盤」打開聽寫，讓手機下載中文的辨識資料。"
        case .cannotAskFromHere:
            "這個版本少了詢問語音辨識權限的說明，問不了。"
        case .recognitionFailed, nil:
            "系統的語音辨識回報了錯誤（\(kind(of: error))）。"
        }
    }

    /// Which error, for the log and for a person to read back: a case or a domain and a
    /// code, never what an error says in its own words.
    private static func kind(of error: any Error) -> String {
        switch error as? AppleSpeechEngine.EngineError {
        case .notAuthorised(let status): return "not authorised, status \(status.rawValue)"
        case .unsupportedLanguage: return "no recogniser for the language"
        case .onDeviceUnavailable: return "not available on the device"
        case .cannotAskFromHere: return "no usage description"
        case .recognitionFailed: return "recognition failed"
        case nil:
            let error = error as NSError
            return "\(error.domain) \(error.code)"
        }
    }
}
