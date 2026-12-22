import AppKit
import AppleSpeechEngine
import Foundation
import Qwen3ASREngine
import SayingTypeCore
import SayingTypeInterface
import SayingTypePlatform
import WhisperKitEngine
import os

/// Holds the key, speak, release, text appears. This is the product.
///
/// Everything it does is arranged around one deadline: the gap between releasing the key and
/// seeing the words. Recognition is fast, about a second for six seconds of speech, but
/// loading the model is not, so the model is loaded once at launch and kept warm. A user who
/// waits twenty seconds on their first sentence concludes the tool is broken.
@MainActor
final class DictationController {

    typealias State = DictationStatus.State

    private(set) var state: State = .loading {
        didSet {
            // Written down, because the indicator shows a failure for six seconds and
            // then it is gone, and "it said the engine cannot be used" is all that is left
            // to go on. The reason is an error's description, never anything dictated.
            if case .failed(let reason) = state {
                Self.log.error("failed: \(reason, privacy: .public)")
            }
            announce()
        }
    }
    private static let log = Logger(subsystem: "dev.sayingtype.SayingType", category: "app")
    var onStateChange: ((State) -> Void)?

    /// What a person has chosen. The settings window and the menu change it; this class
    /// hears of each change through `settingsChanged` and acts on it.
    let settings: AppSettings
    /// What this class is doing, for anything on screen that describes it.
    let status = DictationStatus()

    var mode: Mode { settings.mode }
    var profile: String { settings.profile }
    var model: String { settings.model }
    var trigger: Trigger { settings.trigger }
    private var showsResults: Bool { settings.showsResults }
    private var showsLivePreview: Bool { settings.showsLivePreview }

    init(settings: AppSettings) {
        self.settings = settings
        recorder.microphoneUID = settings.microphoneUID
        settings.onChange = { [weak self] change in self?.settingsChanged(change) }
        arrangeIndicator()
        indicator.onMoved = { [weak self] place in self?.settings.indicatorPlace = place }
        // Taking hold of it while dictating is not a shortcut, and does not cost the
        // sentence.
        holdMonitor.isOnIndicator = { [weak self] point in
            self?.indicator.takesPress(at: point) ?? false
        }
        indicator.onClick = { [weak self] in self?.indicatorClicked() }
        mouseMonitor.mayBegin = { [weak self] point in self?.mayBeginByMouse(at: point) ?? false }
    }

    private func arrangeIndicator() {
        indicator.arrange(
            transparency: settings.indicatorTransparency, place: settings.indicatorPlace)
    }

    /// Shows the indicator to somebody who wants to move it or is changing how it looks,
    /// who would otherwise have to dictate a sentence to have it in front of them. Long
    /// enough to go and fetch it, and for as long as it is held.
    func showIndicatorSample() {
        guard state != .recording, state != .thinking else { return }
        indicator.show(message: "用滑鼠拖曳就能移動")
        hideIndicator(after: 6)
    }

    private func settingsChanged(_ change: AppSettings.Change) {
        switch change {
        case .model:
            // The settings window stays open while the keys still work, so a recording
            // may be under way. Dropped first, or it would be left with nothing to end it:
            // the state it ends from is about to become "loading".
            cancelRecording(.modelChanged)
            engine = nil
            Task { await loadModel() }
        case .trigger:
            cancelRecording(.triggerChanged)
            // A shortcut some other program owns is a failure a person can undo where
            // they made it, so choosing again starts clean and does not stay failed.
            let hadFailed = isFailed
            registerTrigger()
            if hadFailed, !shortcutWasRefused {
                if engine == nil {
                    Task { await loadModel() }
                } else {
                    state = .ready
                }
            }
        case .profile, .mode, .rules:
            pipeline = nil
            historyModel.dictionaryIsInUse = mode.usesDictionary
        case .microphone:
            // Takes effect at the next recording, which is also when it is first needed.
            recorder.microphoneUID = settings.microphoneUID
        case .display:
            break
        case .indicatorTransparency:
            arrangeIndicator()
            showIndicatorSample()
        case .indicatorPlace:
            arrangeIndicator()
            // Put back from the settings. Dragged, it is there to be seen already.
            if settings.indicatorPlace == nil { showIndicatorSample() }
        case .mouse:
            registerMouse()
        case .history:
            // Switched on: what was kept before is put back behind this session's
            // sentences. Switched off: nothing more is kept, and nothing is deleted.
            restoreKeptHistory()
        }
        announce()
    }

    /// Tells the menu and the settings window that what they describe has changed.
    private func announce() {
        status.state = state
        status.triggerHint = triggerHint
        // Unknown until a model has loaded, and then it is the model that says.
        status.canPreview = engine?.previewsWhileSpeaking ?? true
        status.isWaitingForHoldPermission = isWaitingForHoldPermission
        onStateChange?(state)
    }

    /// Models offered in the settings, with what each costs.
    ///
    /// Qwen3-ASR is the default, by the decision of the person who uses this, on
    /// 2026-12-19, after dictating with it. On their voice it was as accurate as Whisper's
    /// large-v3-turbo within what twenty-five sentences can show, and took a quarter of the
    /// time, 0.23 s against 0.87 s. And it keeps its text and its punctuation across a
    /// pause, where Whisper lost commas and, in two long recordings of twenty-five, a third
    /// of what was said. `Qwen3ASREngine` has the rest. One voice was measured, so the
    /// ranking may differ for another, which is why the choice is offered rather than fixed.
    ///
    /// Large v3 turbo is the Whisper to choose: on the same voice it made a third fewer
    /// character errors than `small` for a third of a second more per sentence. `small`
    /// stays for machines where 1.5 GB or that third of a second is too much, and `base`
    /// for the same reason again, though on the same voice it got most characters wrong.
    /// The full large-v3 is gone: no more accurate than turbo and nine times slower.
    /// `WhisperKitEngine.defaultModel` has the figures.
    static let offeredModels: [AppSettings.Model] = [
        .init(name: Qwen3ASREngine.engineName, title: "Qwen3-ASR 1.7B・2.5 GB・建議，最快"),
        .init(name: WhisperKitEngine.defaultModel, title: "Whisper large-v3-turbo・1.5 GB"),
        .init(name: appleSpeech, title: "Apple 內建・繁體中文・不必下載"),
        .init(name: "openai_whisper-small", title: "Whisper small・477 MB・較輕，較不準"),
        .init(name: "openai_whisper-base", title: "Whisper base・146 MB・最輕，最不準"),
    ]

    /// What is loaded until a person chooses otherwise. Somebody who never chose, and so
    /// had Whisper, has this from the next launch, and it downloads 2.5 GB the first time;
    /// the settings say so while it does.
    static let defaultModel = Qwen3ASREngine.engineName

    /// Selects the system recogniser rather than a Whisper model.
    ///
    /// Offered because Whisper is not right for everyone: it is trained on a hundred
    /// languages at once and invents fluent text when unsure, where the system recogniser is
    /// trained on this variety and returns less, or nothing. For a tool that promises to
    /// write what was said, returning nothing is the better failure.
    static let appleSpeech = "apple-speech"

    /// False for an engine that cannot preview, so the menu can say so instead of
    /// offering a setting that does nothing.
    var canPreview: Bool { engine?.previewsWhileSpeaking ?? false }

    private var previewTask: Task<Void, Never>?

    private let hotkey = PushToTalkHotkey(id: 1)
    /// Watches for right Command held on its own. Separate from `hotkey` because Carbon
    /// cannot register a bare modifier; see `ModifierHoldMonitor`.
    private let holdMonitor = ModifierHoldMonitor()
    /// Registered only while recording, so Escape keeps its ordinary meaning the rest of the
    /// time. A dictation that has gone wrong — the wrong words, the wrong moment, a sentence
    /// abandoned halfway — should be droppable without putting anything on screen or on the
    /// clipboard, and without waiting for a recogniser to finish work nobody wants.
    private let cancelKey = PushToTalkHotkey(id: 2)
    /// Watches the mouse, once a person has asked for it to begin recordings; see
    /// `MouseHoldMonitor`.
    private let mouseMonitor = MouseHoldMonitor()
    /// The ring that fills by the pointer while the mouse is held still.
    private let ring = PointerRing()
    /// True while the recording under way was begun with the mouse, and goes on with
    /// nothing held.
    private var isHandsFree = false
    private var mouseRetry: Timer?
    /// The mouse was switched off during a recording begun with it, which still needs the
    /// mouse to end it. The switch is made when it has ended.
    private var mouseChangeWaits = false
    private let recorder = AudioRecorder()
    private let indicator = RecordingIndicator()
    private let results = ResultPanel()
    private var engine: (any TranscriptionEngine)?
    private var pipeline: Pipeline?
    /// What the person's own files looked like when `pipeline` was built from them.
    private var pipelineStamp: PersonalFilesStamp?
    /// Whether a file of the person's own has been left out since they were last told.
    private var owesFileWarning = false
    private var levelTimer: Timer?
    private var policy = PushToTalkPolicy(style: .toggle)

    /// True while right Command is the chosen trigger but cannot be watched yet, because
    /// Accessibility has not been granted. The default chord stands in until it is, so
    /// there is never a moment when no key starts a dictation.
    private(set) var isWaitingForHoldPermission = false
    /// Whether the last attempt to register a shortcut was turned down.
    private var shortcutWasRefused = false
    private var holdRetry: Timer?
    /// When the hold was understood, and when what is heard began to be kept.
    private var askedAt: TimeInterval = 0
    private var recordingStartedAt: TimeInterval = 0
    /// False from the moment a recording is asked for until the hold is certain and the
    /// microphone is open. What is heard before that is not kept.
    private var isListening = false
    /// Counts the times the microphone was asked to open, so that word of one opening is
    /// not taken for another's: the one that was let go of too soon, with the next begun.
    private var take = 0
    /// What the microphone said for the current `take`, or nil while it is still opening.
    private var microphoneAnswer: Result<Void, any Error>?
    /// True while the microphone is open, or opening, for a key that has gone down and is
    /// not yet known to be held. Nothing is on screen for it.
    private var isPrepared = false
    private let cue = CueSound()
    private var runawayTimer: Timer?

    /// A microphone opened for a key press is closed again if the press comes to nothing
    /// and nobody says so. Nobody failing to say so should not happen; a microphone left
    /// on is the one thing here that must not.
    private static let longestPreparation: TimeInterval = 3

    /// How long the recording in progress may be, as it was set when it began.
    private var limit = RecordingLimit(minutes: RecordingLimit.usual)
    /// Whether it has been said that the limit is near.
    private var hasSaidLimitIsNear = false
    /// The limit that ended the last recording, if one did, until its ending is shown.
    private var limitReached: RecordingLimit?
    /// Not readied beforehand, as the start cue is: few recordings come to need them, and
    /// nothing hangs on their being a moment late.
    private let nearLimitCue = CueSound(.nearLimit)
    private let atLimitCue = CueSound(.atLimit)

    /// The last thing written, so the menu can offer to copy it if insertion went astray.
    private(set) var lastResult: String?
    /// Enough of the last utterance to put the panel back on screen on request. Someone who
    /// dismissed it, or who was looking elsewhere when it appeared, should not have to say
    /// the sentence again to find out what happened to it.
    private var lastRecognised: String?
    private var lastAnnotated: AnnotatedText?
    private var lastOutcome: ResultPanel.Outcome?

    var hasLastResult: Bool { lastAnnotated != nil }

    /// What was dictated since the app was launched, for the menu and the history
    /// window. Not saved anywhere; see `DictationHistory`.
    private(set) var history = DictationHistory() {
        didSet { historyModel.entries = history.entries }
    }

    /// What the history window reads, kept current from here.
    let historyModel = HistoryModel()

    /// Keeps each sentence on disk while the person has asked for that; see
    /// `HistoryKeeper`, which is where that is asked.
    private lazy var keeper = HistoryKeeper(settings: settings, status: status)

    /// Puts what was kept back in the history, when keeping is on, and says how much
    /// there is either way.
    private func restoreKeptHistory() {
        keeper.restore(newest: history.capacity) { [weak self] kept in
            guard let self else { return }
            self.history.restore(kept)
            self.announce()
        }
    }

    /// Deletes every sentence kept on disk, and empties the history with them: they are
    /// the same sentences.
    func deleteKeptHistory() {
        keeper.deleteAll { [weak self] in
            guard let self else { return }
            self.history.clear()
            self.announce()
        }
    }

    private func connectHistoryWindow() {
        historyModel.dictionaryIsInUse = mode.usesDictionary
        historyModel.copy = { text in
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(text, forType: .string)
        }
        historyModel.clear = { [weak self] in self?.clearHistory() }
        historyModel.tryLesson = { [weak self] heard, meant, sentence in
            self?.tryLesson(heard: heard, meant: meant, on: sentence) ?? .unavailable("")
        }
        historyModel.keep = { [weak self] lesson in self?.keep(lesson) }
        historyModel.revealTaughtWords = {
            let folder = UserLocations.dictionaryDirectory
            try? FileManager.default.createDirectory(
                at: folder, withIntermediateDirectories: true)
            let file = TaughtTerms.file(in: folder)
            if FileManager.default.fileExists(atPath: file.path) {
                NSWorkspace.shared.activateFileViewerSelecting([file])
            } else {
                NSWorkspace.shared.open(folder)
            }
        }
    }

    /// Says what teaching a word would do, without teaching it.
    ///
    /// The sentence is run again from what the engine wrote, once as things are and once
    /// with the lesson, and the two are compared. Comparing with what was typed at the
    /// time would also show every word taught since.
    private func tryLesson(
        heard: String, meant: String, on sentence: DictationHistory.Entry
    ) -> HistoryModel.Trial {
        let pipeline: Pipeline
        do {
            pipeline = try currentPipeline()
        } catch {
            return .unavailable("字典讀不進來，所以現在沒辦法教：\(error)")
        }
        switch TaughtTerms.lesson(
            heard: heard, meant: meant, knowing: pipeline.resolver.dictionary)
        {
        case .failure(let refusal):
            return .refused(refusal)
        case .success(let lesson):
            let source = sentence.recognised.isEmpty ? sentence.text : sentence.recognised
            guard let now = try? pipeline.run(source).rendered,
                let then = try? pipeline.taught(lesson).run(source).rendered
            else { return .ready(lesson, sentence: nil) }
            return .ready(lesson, sentence: then == now ? nil : then)
        }
    }

    /// Writes a taught word to the person's own dictionary and reads the dictionary again,
    /// so that the next sentence has it. Says what went wrong, if something did.
    private func keep(_ lesson: TaughtTerms.Lesson) -> String? {
        do {
            try TaughtTerms.add(lesson, in: UserLocations.dictionaryDirectory)
        } catch let error as TaughtTerms.WriteError {
            // Never the word: what a person teaches is made of what they say.
            Self.log.error("a taught word was not kept: the file could not be read")
            switch error {
            case .unreadable(let url, _):
                return "\(url.lastPathComponent) 讀不進來，所以沒有寫入。請先修好或刪掉那個檔案。"
            }
        } catch {
            // Which failure, and not its description, which names the folder it was in.
            let failure = error as NSError
            Self.log.error(
                """
                a taught word was not kept: \(failure.domain, privacy: .public) \
                \(failure.code)
                """)
            return "寫不進個人字典：\(error.localizedDescription)"
        }
        Self.log.notice("a word was taught from the history window")
        pipeline = nil
        do {
            _ = try currentPipeline()
        } catch {
            return "已經寫進個人字典，可是字典重新讀取失敗：\(error)"
        }
        return nil
    }

    /// Puts the last result back on screen, for someone who asked to see it.
    func showLastResult() {
        presentLastResult(staying: Self.requestedStay)
    }

    /// A result somebody asked for stays long enough to read and to use its buttons.
    private static let requestedStay = 15.0

    private func presentLastResult(staying seconds: Double? = nil) {
        guard let recognised = lastRecognised, let annotated = lastAnnotated,
            let outcome = lastOutcome
        else { return }
        results.show(
            recognised: recognised, result: annotated, outcome: outcome, staying: seconds)
    }

    /// Puts a sentence from the history on the clipboard.
    func copyFromHistory(id: Int) {
        guard let entry = history.entry(id: id) else { return }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(entry.text, forType: .string)
        guard state != .recording, state != .thinking else { return }
        indicator.show(message: "已複製到剪貼簿", tone: .good)
        hideIndicator(after: 1.2)
    }

    func clearHistory() {
        history.clear()
        announce()
    }

    /// Keeps how a dictation ended, and shows what that ending calls for.
    ///
    /// A sentence that went in gets a word in the indicator, which then rises and is
    /// gone; the sentence is in the page and in the history. Only what went wrong gets
    /// the panel, and in its short form: what happened and why.
    private func remember(
        recognised: String, result: AnnotatedText, outcome: ResultPanel.Outcome
    ) {
        lastRecognised = recognised
        lastAnnotated = result
        lastOutcome = outcome
        let limit = limitReached
        limitReached = nil
        switch outcome.ending(
            showingNotices: showsResults, filesLeftOut: owesFileWarning, limit: limit)
        {
        case .nothing:
            indicator.hide()
        case .notice(let words):
            indicator.show(message: words, tone: .good)
            hideIndicator(after: ResultPanel.noticeStay, rising: true)
        case .warning(let words):
            // Still owed when it was the limit that was said.
            if limit == nil { owesFileWarning = false }
            indicator.show(message: words, tone: .warning)
            hideIndicator(after: 5)
        case .remark(let words):
            indicator.show(message: words)
            hideIndicator(after: ResultPanel.remarkStay)
        case .panel:
            indicator.hide()
            results.show(recognised: recognised, result: result, outcome: outcome, brief: true)
        }
    }

    /// Says that nothing was heard, and keeps nothing.
    ///
    /// Not through `remember`: the last sentence is what somebody asks the menu for when
    /// a sentence did not arrive, and a key held by accident must not take its place.
    private func sayNothingWasHeard(in samples: [Float]) {
        let silence = ResultPanel.Silence(samples: samples)
        // How long and how loud, for whoever did speak and is told this.
        Self.log.notice(
            """
            nothing was heard in \(String(format: "%.1f", silence.seconds), privacy: .public) s, \
            peak \(String(format: "%.4f", silence.peak), privacy: .public)
            """)
        let outcome = silence.outcome
        switch outcome.ending(showingNotices: showsResults) {
        case .panel:
            indicator.hide()
            results.show(
                recognised: "", result: AnnotatedText(raw: ""), outcome: outcome, brief: true)
        case .remark(let words), .notice(let words), .warning(let words):
            indicator.show(message: words)
            hideIndicator(after: ResultPanel.remarkStay)
        case .nothing:
            indicator.hide()
        }
    }

    /// One line saying how to dictate with whichever trigger is live right now.
    var triggerHint: String {
        if holdMonitor.isRunning {
            return "按住\(ModifierHoldMonitor.keyTitle) 說話，放開結束"
        }
        let chord = hotkey.shortcut?.description ?? PushToTalkHotkey.Shortcut.default.description
        if isWaitingForHoldPermission {
            return "\(ModifierHoldMonitor.keyTitle) 需要輔助使用權限，暫時用 \(chord)"
        }
        return "按 \(chord) 開始，再按一次結束"
    }

    /// How to end the recording in progress, for the indicator.
    private var endingHint: String {
        if holdMonitor.isRunning { return "放開\(ModifierHoldMonitor.keyTitle) 結束" }
        let chord = hotkey.shortcut?.description ?? PushToTalkHotkey.Shortcut.default.description
        return "\(chord) 結束"
    }

    // MARK: - Lifecycle

    func start() {
        connectHistoryWindow()
        results.onOpenSettings = { Permissions.openSettings(for: .accessibility) }
        results.onInsertAgain = { text in
            // The panel never takes focus, so the insertion point is still wherever the
            // person was typing when they pressed the button.
            _ = try? TextInserter.insert(text)
        }
        registerTrigger()
        registerMouse()
        restoreKeptHistory()
        // The audio system takes seconds to answer the first question a process asks it.
        // Asked now, on the recorder's own queue, it has answered before any key is held.
        recorder.warmUp()
        // Conversion still works without the table of phrases, by the system's rules
        // alone, and nothing on screen would say why 重複 had become 重復. The log does.
        if let phrases = PhraseTable.shipped {
            Self.log.notice("the phrase table has \(phrases.count) phrases")
        } else {
            Self.log.error("the phrase table was not found; converting by the system's rules")
        }
        // Read now and not at the first sentence, so that a file of the person's own that
        // had to be left out is in the menu before they dictate, and so that the first
        // sentence does not wait for the dictionary to be indexed. A failure here is the
        // first sentence's to report, as it always was.
        _ = try? currentPipeline()
        guard !isFailed else { return }
        Task { await loadModel() }
    }

    func stop() {
        holdRetry?.invalidate()
        holdRetry = nil
        holdMonitor.stop()
        mouseRetry?.invalidate()
        mouseRetry = nil
        mouseMonitor.stop()
        ring.hide()
        hotkey.unregister()
        cancelKey.unregister()
        previewTask?.cancel()
        previewTask = nil
        policy.reset()
        runawayTimer?.invalidate()
        levelTimer?.invalidate()
        isListening = false
        isPrepared = false
        recorder.finish()
        indicator.hide()
        results.hide()
    }

    private func loadModel() async {
        // The model may be changed again before this one has loaded. Whichever was asked
        // for last is the one that counts, so an earlier load that finishes later is
        // dropped and not installed over it.
        let model = self.model
        status.modelIsInstalled =
            !Qwen3ASREngine.handles(model) || Qwen3ASREngine.isInstalled(model)
        state = .loading
        let engine: any TranscriptionEngine =
            if model == Self.appleSpeech {
                AppleSpeechEngine(language: "zh-TW")
            } else if Qwen3ASREngine.handles(model) {
                Qwen3ASREngine(model: model)
            } else {
                WhisperKitEngine(model: model)
            }
        // A model that is not on disk yet is gigabytes away, and five minutes is not
        // always enough for that; one that is on disk loads in seconds.
        let limit: Double =
            if model == Self.appleSpeech {
                25
            } else if Qwen3ASREngine.handles(model), !Qwen3ASREngine.isInstalled(model) {
                3600
            } else {
                300
            }
        do {
            // Bounded, because preparation can hang rather than fail. Authorising speech
            // recognition waits on a system prompt that may never be answered, and a large
            // Whisper model compiling for the Neural Engine can take minutes; without a
            // limit either leaves the app in .loading forever, where every key press says
            // "still loading" and nothing ever changes.
            try await Self.withTimeout(seconds: limit) {
                try await engine.prepare { _ in }
            }
            guard model == self.model else { return }
            self.engine = engine
            status.modelIsInstalled = true
            state = .ready
        } catch is TimedOut {
            guard model == self.model else { return }
            state = .failed(
                model == Self.appleSpeech
                    ? "系統語音辨識沒有回應。可能是尚未允許「語音辨識」權限，"
                        + "或繁體中文的離線語音資料還沒下載完成。"
                    : "模型載入逾時。"
            )
        } catch {
            guard model == self.model else { return }
            state = .failed("\(error)")
        }
    }

    private struct TimedOut: Error {}

    private static func withTimeout(
        seconds: Double,
        _ body: @escaping @Sendable () async throws -> Void
    ) async throws {
        try await withThrowingTaskGroup(of: Void.self) { group in
            group.addTask { try await body() }
            group.addTask {
                try await Task.sleep(nanoseconds: UInt64(seconds * 1_000_000_000))
                throw TimedOut()
            }
            defer { group.cancelAll() }
            try await group.next()
        }
    }

    // MARK: - The dictation path

    private var isFailed: Bool {
        if case .failed = state { return true }
        return false
    }

    private func registerTrigger() {
        abandonPreparation()
        hotkey.unregister()
        holdMonitor.stop()
        holdRetry?.invalidate()
        holdRetry = nil
        isWaitingForHoldPermission = false
        shortcutWasRefused = false

        switch trigger {
        case .chord(let shortcut):
            registerChord(shortcut)
        case .holdRightCommand:
            guard !startHoldMonitor() else { return }
            // Accessibility is granted in System Settings and the answer arrives whenever
            // the person gets to it, so this is the normal state of a first launch rather
            // than an error. The chord works without any permission and stands in; the
            // retry picks the grant up without a relaunch.
            isWaitingForHoldPermission = true
            registerChord(.default)
            holdRetry = Timer.scheduledTimer(withTimeInterval: 2, repeats: true) { [weak self] _ in
                MainActor.assumeIsolated {
                    guard let self, self.state != .recording, self.startHoldMonitor() else {
                        return
                    }
                    self.holdRetry?.invalidate()
                    self.holdRetry = nil
                    self.isWaitingForHoldPermission = false
                    self.hotkey.unregister()
                    self.policy.reset()
                    // Nothing about `state` changed, but the menu describes the trigger.
                    self.announce()
                }
            }
        }
    }

    private func startHoldMonitor() -> Bool {
        do {
            try holdMonitor.start(
                onPrepare: { [weak self] in self?.prepareRecording() },
                onAbandon: { [weak self] in self?.abandonPreparation() },
                onStart: { [weak self] in self?.holdUnderstood() ?? false },
                onStop: { [weak self] in self?.endRecording() },
                onCancel: { [weak self] in self?.cancelRecording(.shortcut) }
            )
            return true
        } catch {
            return false
        }
    }

    /// Right Command has been held long enough. It begins a recording, or ends one begun
    /// with the mouse, as the next press of a latched chord does; what was said is typed.
    private func holdUnderstood() -> Bool {
        if isHandsFree, state == .recording {
            Self.log.notice("a recording begun with the mouse was ended with the key")
            endRecording()
            return false
        }
        return beginRecording()
    }

    /// Watches the mouse, or stops, as the settings say.
    private func registerMouse() {
        mouseMonitor.threshold = TimeInterval(settings.mouseHoldSeconds)
        if isHandsFree, !settings.startsByMouse {
            mouseChangeWaits = true
            return
        }
        mouseChangeWaits = false
        mouseRetry?.invalidate()
        mouseRetry = nil
        status.isWaitingForMousePermission = false
        guard settings.startsByMouse else {
            ring.hide()
            mouseMonitor.stop()
            return
        }
        guard !mouseMonitor.isRunning, !startMouseMonitor() else { return }
        // As with the key: Accessibility arrives whenever the person gets to it, and is
        // picked up without a relaunch.
        status.isWaitingForMousePermission = true
        mouseRetry = Timer.scheduledTimer(withTimeInterval: 2, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self, self.startMouseMonitor() else { return }
                self.mouseRetry?.invalidate()
                self.mouseRetry = nil
                self.status.isWaitingForMousePermission = false
            }
        }
    }

    private func startMouseMonitor() -> Bool {
        do {
            try mouseMonitor.start(
                onRing: { [weak self] point, held, lasting in
                    self?.ring.show(at: point, heldFor: held, of: lasting)
                },
                onPrepare: { [weak self] in self?.prepareRecording() },
                onArm: { [weak self] in self?.mouseHeldLongEnough() },
                onStart: { [weak self] in self?.beginByMouse() ?? false },
                onAbandon: { [weak self] in self?.mouseGaveUp() },
                onEnd: { [weak self] in self?.endRecording() }
            )
            return true
        } catch {
            return false
        }
    }

    /// Whether a press of the mouse here may begin a recording.
    ///
    /// Not on SayingType's own windows: a slider held still in the settings is not a wish
    /// to dictate into them, and the indicator is moved and clicked. Not in the menu bar or
    /// the Dock, where nothing is typed and a long press opens a menu that would still be
    /// open when the text came. And not while a recording is under way.
    private func mayBeginByMouse(at point: CGPoint) -> Bool {
        guard state != .recording,
            let screen = NSScreen.screens.first(where: { $0.frame.contains(point) }),
            screen.visibleFrame.contains(point)
        else { return false }
        return !NSApp.windows.contains { $0.isVisible && $0.frame.contains(point) }
    }

    /// The mouse has been held still long enough: letting go will begin.
    ///
    /// The sound is the one that says "now", because letting go is the moment. When the
    /// microphone is listening by then, as it usually is, none follows it; see `listen`.
    /// Only while a recording can begin. Not while the last sentence is still being
    /// recognised, either: it may be done by the release, and it may not, and then
    /// letting go says 還在辨識上一句 after a sound that said "now".
    private func mouseHeldLongEnough() {
        ring.arm()
        guard state == .ready else { return }
        guard settings.playsStartCue else { return }
        cue.play()
        cueIsQuietUntil = ProcessInfo.processInfo.systemUptime + Self.cueGap
    }

    /// Two sounds closer together than this are heard as one sounding over the other.
    private static let cueGap: TimeInterval = 0.5
    /// Until when the sound that says "now" is not played again.
    private var cueIsQuietUntil: TimeInterval = 0

    private func beginByMouse() -> Bool {
        ring.hide()
        return beginRecording(byMouse: true)
    }

    /// The press moved, was let go too soon, or met another key or button.
    private func mouseGaveUp() {
        ring.hide()
        abandonPreparation()
    }

    /// A click on the indicator ends a recording begun with the mouse, which has no key to
    /// let go of, and what was said is typed. At any other time it does nothing.
    private func indicatorClicked() {
        guard isHandsFree, state == .recording else { return }
        Self.log.notice("a recording begun with the mouse was ended on the indicator")
        endRecording()
    }

    private func registerChord(_ shortcut: PushToTalkHotkey.Shortcut) {
        do {
            try hotkey.register(
                shortcut,
                onPress: { [weak self] in self?.keyWentDown() },
                onRelease: { [weak self] in self?.keyCameUp() }
            )
        } catch {
            // Almost always because something else owns the chord already. Naming it is the
            // difference between a user changing the shortcut and concluding the app is
            // broken.
            shortcutWasRefused = true
            state = .failed("無法註冊快捷鍵 \(shortcut.description)，可能已被其他程式佔用。")
        }
    }

    private func keyWentDown() {
        if isHandsFree, state == .recording {
            Self.log.notice("a recording begun with the mouse was ended with the shortcut")
            endRecording()
            return
        }
        switch policy.press(at: ProcessInfo.processInfo.systemUptime) {
        case .start:
            // The policy has already moved to recording, so a refusal here has to put it
            // back or the next press would be read as the one that ends a recording that
            // never began.
            if !beginRecording() { policy.reset() }
        case .stop:
            endRecording()
        case .latch, .ignore:
            break
        }
    }

    private func keyCameUp() {
        switch policy.release(at: ProcessInfo.processInfo.systemUptime) {
        case .stop:
            endRecording()
        case .latch:
            indicator.setStatus("再按一次結束・Esc 取消")
        case .start, .ignore:
            break
        }
    }

    /// The key has gone down and may be held. Opens the microphone and shows nothing.
    ///
    /// A microphone takes about as long to open as a hold takes to be recognised, so one
    /// opened now is listening by the time the indicator appears. The price is that it
    /// is also opened for a press that turns out to be a shortcut, for a fraction of a
    /// second, with its light on. Nothing heard then is kept or recognised: it is closed
    /// by `abandonPreparation`, and what a real recording heard before the sound that
    /// says "now" is dropped in `listen`. A person who would rather wait than see the
    /// light can turn this off.
    private func prepareRecording() {
        guard settings.opensMicrophoneEarly, state == .ready, !isPrepared else { return }
        // Headphones leave their music mode the moment their microphone is opened, and a
        // phone lending its microphone chimes. Those wait until the hold is certain.
        // Asked only once the audio system is awake: before that the question itself
        // would hold this thread for seconds.
        guard recorder.hasWarmedUp,
            let device = InputDevices.current(chosen: settings.microphoneUID),
            !device.isDisturbedByOpening
        else { return }

        isPrepared = true
        let take = openMicrophone()
        if settings.playsStartCue { cue.prepare() }
        DispatchQueue.main.asyncAfter(deadline: .now() + Self.longestPreparation) { [weak self] in
            guard let self, self.isPrepared, self.take == take else { return }
            self.abandonPreparation()
        }
    }

    /// It was a tap or a shortcut. Closes what `prepareRecording` opened.
    private func abandonPreparation() {
        guard isPrepared else { return }
        isPrepared = false
        recorder.finish()
    }

    /// Asks for the microphone, and returns the number its answer will carry.
    private func openMicrophone() -> Int {
        take += 1
        let take = take
        microphoneAnswer = nil
        recorder.begin { [weak self] opened in
            Task { @MainActor in self?.microphoneAnswered(opened, take: take) }
        }
        return take
    }

    /// - Parameter byMouse: whether it was begun by letting go of a mouse button held
    ///   still, and so goes on with nothing held until the mouse, a key or Escape ends it.
    @discardableResult
    private func beginRecording(byMouse: Bool = false) -> Bool {
        guard state == .ready else {
            abandonPreparation()
            // Every state that is not ready says so. A key press that produces nothing at
            // all is the worst available outcome: it reads as the shortcut being broken, so
            // the natural response is to press it again, and again, which is exactly what
            // happened. A failed engine in particular used to be completely silent.
            switch state {
            case .loading:
                indicator.show(message: "還在載入語音模型…")
                hideIndicator(after: 2)
            case .thinking:
                indicator.show(message: "還在辨識上一句")
                hideIndicator(after: 2)
            case .failed(let reason):
                indicator.show(message: "引擎無法使用：\(reason.prefix(60))", tone: .warning)
                hideIndicator(after: 6)
            case .ready, .recording:
                break
            }
            return false
        }
        // The indicator now, and the microphone opened elsewhere. Opening it takes half
        // a second on a good day, and while this thread waited for it nothing was drawn
        // and no key was heard: the hold was understood at half a second and shown at one.
        if !isPrepared { _ = openMicrophone() }
        isPrepared = false
        isListening = false
        state = .recording
        askedAt = ProcessInfo.processInfo.systemUptime
        try? cancelKey.register(
            .escape,
            onPress: { [weak self] in self?.cancelRecording(.escape) },
            onRelease: {}
        )
        limit = RecordingLimit(minutes: settings.recordingMinutes)
        limitReached = nil
        hasSaidLimitIsNear = false
        startLimit()
        isHandsFree = byMouse
        if byMouse {
            Self.log.notice("a recording was begun with the mouse")
            // Its end, and some more: the gate takes itself away after that whatever
            // happens here.
            mouseMonitor.withholdMiddleButton(for: limit.seconds + 30)
        }
        switch microphoneAnswer {
        case nil where byMouse:
            indicator.show(
                handsFree: "啟動中…", listening: false, previewing: showsLivePreview && canPreview)
        case nil:
            indicator.show(opening: "麥克風啟動中…", previewing: showsLivePreview && canPreview)
        case .success:
            listen(atRelease: byMouse)
        case .failure(let error):
            refuseRecording(error)
        }
        return true
    }

    /// Counts the limit from now. Once when the recording is asked for, in case the
    /// microphone never answers, and again when it does, so that the time it took to open
    /// is not taken from the person speaking.
    private func startLimit() {
        runawayTimer?.invalidate()
        runawayTimer = Timer.scheduledTimer(
            withTimeInterval: limit.seconds, repeats: false
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self, self.state == .recording else { return }
                self.reachLimit()
            }
        }
    }

    /// The recording is as long as one may be. What was said is recognised and typed as if
    /// the key had been let go of, and the person, who is likely still speaking, is told.
    ///
    /// The key may still be down, and its release then means nothing. A second recording is
    /// not begun by itself: they have to let go and press again.
    private func reachLimit() {
        let wasListening = isListening
        Self.log.notice("the recording reached its limit of \(self.limit.minutes) minutes")
        if wasListening { limitReached = limit }
        endRecording()
        // After the recording has been told to end, so the sound is not in it.
        if wasListening { atLimitCue.play() }
    }

    /// The microphone is listening, or has refused.
    private func microphoneAnswered(_ opened: Result<Void, any Error>, take: Int) {
        // An opening that was let go of, with another begun since.
        guard take == self.take else { return }
        microphoneAnswer = opened
        // Not yet known to be a hold: nothing is on screen, and the answer waits for
        // `beginRecording`. Or already ended, in which case whatever ended it has asked
        // for the microphone to be closed again.
        guard state == .recording, !isListening else { return }
        switch opened {
        case .success: listen()
        case .failure(let error): refuseRecording(error)
        }
    }

    /// The microphone would not open.
    private func refuseRecording(_ error: any Error) {
        // Which kind of failure and nothing more: what the engine said may name a device.
        let kind =
            switch error as? AudioRecorder.RecordingError {
            case .permissionDenied: "no permission"
            case .noInputDevice: "no input device"
            case .cannotConvert: "its format could not be converted"
            case .engineFailed: "the audio engine failed"
            case nil: "an unknown error"
            }
        Self.log.error("the microphone did not open: \(kind, privacy: .public)")
        // Said, and then forgotten. This used to be recorded as the engine having
        // failed, which nothing ever cleared, so one press made in the second that
        // headphones were connecting left every later press answering "the engine
        // cannot be used" until the app was relaunched. A microphone that would not
        // start is a fact about this moment. The next press tries again.
        stopCapture()
        recorder.finish()
        state = .ready
        indicator.show(message: Self.reason(forRecording: error), tone: .warning)
        hideIndicator(after: 2.5)
    }

    /// The hold is certain and the microphone is open. From here on, what is heard is the
    /// sentence, and a sound says so.
    ///
    /// A sound, because whoever is dictating is looking at what they are writing and not
    /// at the indicator. It is asked for after listening has begun and not before: see
    /// `CueSound` for why nothing waits for it to pass.
    ///
    /// - Parameter atRelease: whether it listens in the moment a mouse button held still
    ///   was let go of. The sound was played when the hold was long enough, and letting go
    ///   is the moment, so a second one would only sound on top of the first. When the
    ///   microphone was still opening, it is owed, and played when it listens, unless
    ///   that is so soon after the first that the two would run together.
    private func listen(atRelease: Bool = false) {
        guard state == .recording, !isListening else { return }
        // The room while the key, or the button, was being held down.
        recorder.discardCaptured()
        let now = ProcessInfo.processInfo.systemUptime
        if settings.playsStartCue, !atRelease, now >= cueIsQuietUntil { cue.play() }
        isListening = true
        recordingStartedAt = ProcessInfo.processInfo.systemUptime
        startLimit()
        // How long the person waited between being understood and being heard.
        let waited = Int((recordingStartedAt - askedAt) * 1000)
        Self.log.notice("listening \(waited) ms after the key was understood")
        let previewing = showsLivePreview && canPreview
        if isHandsFree {
            indicator.show(
                handsFree: limit.brief(after: 0), listening: true, previewing: previewing)
        } else {
            indicator.show(ending: endingHint, previewing: previewing)
        }
        if policy.phase == .latched {
            // The key was let go while the microphone was opening.
            indicator.setStatus("再按一次結束・Esc 取消")
        }
        if previewing { startPreview() }
        levelTimer = Timer.scheduledTimer(withTimeInterval: 0.05, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                self.indicator.update(peak: self.recorder.recentPeak())
                let elapsed = ProcessInfo.processInfo.systemUptime - self.recordingStartedAt
                let status =
                    self.isHandsFree
                    ? self.limit.brief(after: elapsed)
                    : self.limit.status(
                        after: elapsed, isLatched: self.policy.phase == .latched,
                        ending: self.endingHint)
                if let status { self.indicator.setStatus(status) }
                if !self.hasSaidLimitIsNear, self.limit.secondsLeft(after: elapsed) != nil {
                    self.hasSaidLimitIsNear = true
                    self.nearLimitCue.play()
                }
            }
        }
    }

    /// What threw a recording away, for the log.
    private enum Discard: String {
        case escape = "Escape"
        case shortcut = "a key or a click during the hold"
        case modelChanged = "a change of model"
        case triggerChanged = "a change of trigger"
    }

    /// Throws away the recording in progress. Nothing is transcribed, nothing is inserted,
    /// nothing reaches the clipboard and no panel appears.
    private func cancelRecording(_ reason: Discard) {
        guard state == .recording else { return }
        // Said, because nothing else is: no insertion, no notice that stays.
        Self.log.notice(
            """
            a recording\(self.isHandsFree ? " begun with the mouse" : "", privacy: .public) \
            was discarded by \(reason.rawValue, privacy: .public)
            """)
        stopCapture()
        isListening = false
        recorder.finish()
        state = .ready
        indicator.show(message: "已取消")
        hideIndicator(after: 1.2)
    }

    /// Starts asking the engine for the text so far. Ends when `previewTask` is cancelled.
    private func startPreview() {
        guard let engine, let pipeline = try? currentPipeline() else { return }
        let context = ContextEngine(
            dictionary: pipeline.resolver.dictionary,
            tokenBudget: engine.vocabularyTokenBudget
        ).makeContext(profile: profile, appBundleID: TextInserter.frontmostApplication)
        let recorder = self.recorder
        previewTask = Task {
            await LivePreview.run(
                engine: engine,
                context: context,
                recorded: { recorder.samples(from: $0) },
                show: { [weak self] text in await self?.showPreview(text, through: pipeline) }
            )
        }
    }

    /// Shown as it will be typed: through the same dictionary and rules as the final text,
    /// so a name does not change its spelling at the moment the key is released.
    private func showPreview(_ text: String, through pipeline: Pipeline) {
        // An attempt that was already on its way back when the key was released.
        guard state == .recording else { return }
        let corrected = (try? pipeline.run(text).rendered) ?? text
        indicator.update(
            preview: LivePreview.ending(
                of: corrected, columns: RecordingIndicator.previewColumns))
    }

    private func stopCapture() {
        // First, so that the engine is free by the time the whole recording reaches it.
        previewTask?.cancel()
        previewTask = nil
        policy.reset()
        holdMonitor.reset()
        // Gives the middle button back to the applications.
        mouseMonitor.reset()
        ring.hide()
        if isHandsFree {
            isHandsFree = false
            if mouseChangeWaits {
                // Not from inside the monitor's own callback, which this may be.
                DispatchQueue.main.async { [weak self] in self?.registerMouse() }
            }
        }
        cancelKey.unregister()
        levelTimer?.invalidate()
        levelTimer = nil
        runawayTimer?.invalidate()
        runawayTimer = nil
    }

    private func endRecording() {
        guard state == .recording else { return }
        stopCapture()

        guard isListening else {
            // Let go before the microphone was listening, so there is nothing to
            // recognise. Brushing the key gets no comment. Someone who held it for a
            // second and more was speaking, and is owed the reason nothing came of it.
            let waited = ProcessInfo.processInfo.systemUptime - askedAt
            Self.log.notice(
                """
                a recording ended \(String(format: "%.1f", waited), privacy: .public) s \
                after it was asked for, before the microphone was listening
                """)
            recorder.finish()
            state = .ready
            if waited > 1 {
                indicator.show(message: "麥克風還沒啟動，沒有錄到", tone: .warning)
                hideIndicator(after: 2)
            } else {
                indicator.hide()
            }
            return
        }
        isListening = false

        // Anything this short is a stray keypress rather than speech.
        guard recorder.capturedSeconds > 0.3 else {
            Self.log.notice("a recording too short to be speech was dropped")
            recorder.finish()
            indicator.hide()
            state = .ready
            return
        }

        state = .thinking
        // The words stay on screen while the real answer is worked out.
        indicator.setWorking(limitReached?.working ?? "辨識中…")

        // The frontmost application is captured now, before any of our own windows could
        // change it, both for the per-app profile later and so insertion goes to the right
        // place.
        let target = TextInserter.frontmostApplication

        recorder.finish { [weak self] samples in
            Task { @MainActor in await self?.finish(samples: samples, target: target) }
        }
    }

    private func finish(samples: [Float], target: String?) async {
        // The indicator is not taken away here. Every way out below says what becomes of
        // it, because two of them have something to say in it: that the sentence went in,
        // and that recognition failed. Hidden here, as it used to be, the second was
        // shown and taken away in the same moment and nobody ever saw it.
        defer {
            if case .thinking = state { state = .ready }
        }
        guard let engine else {
            indicator.hide()
            return
        }

        do {
            let pipeline = try currentPipeline()
            let context = ContextEngine(
                dictionary: pipeline.resolver.dictionary,
                tokenBudget: engine.vocabularyTokenBudget
            ).makeContext(profile: profile, appBundleID: target)
            let transcript = try await engine.transcribe(audio: samples, context: context)
            let result = try pipeline.run(transcript.text)
            let text = result.rendered

            guard !text.isEmpty else {
                if transcript.text.allSatisfy(\.isWhitespace) {
                    // An engine that answers with nothing, where the others throw.
                    sayNothingWasHeard(in: samples)
                } else {
                    // Something was written and the rules took all of it. That is kept,
                    // so that what was written can be looked at.
                    remember(
                        recognised: transcript.text,
                        result: result,
                        outcome: ResultPanel.Silence(samples: samples).outcome
                    )
                }
                return
            }
            lastResult = text

            do {
                let method = try TextInserter.insert(text)
                record(text, reachedCursor: true, recognised: transcript.text, result: result)
                // A paste is sent and not seen to arrive, so it is not called more than
                // it is. If nothing appeared, the sentence is in the history.
                remember(
                    recognised: transcript.text, result: result,
                    outcome: method.isVerified ? .inserted : .pasted)
            } catch {
                record(text, reachedCursor: false, recognised: transcript.text, result: result)
                // The sentence must not be lost. Insertion fails for reasons a person can act
                // on, such as focus sitting on something that takes no text, so the result
                // goes to the clipboard and the panel says where it went.
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(text, forType: .string)
                // Shown whatever the setting is: a sentence that did not reach the cursor
                // is exactly the case someone needs to see.
                remember(
                    recognised: transcript.text, result: result,
                    outcome: .copiedBecauseInsertionFailed(
                        reason: Self.reason(for: error),
                        needsPermission: Self.isPermissionProblem(error)
                    ))
            }
        } catch TranscriptionError.emptyResult {
            // Every engine says it heard nothing by throwing this. It is no failure of
            // recognition: nobody spoke, or the microphone gave nothing to recognise.
            state = .ready
            sayNothingWasHeard(in: samples)
        } catch {
            // The state is still "thinking" until this function has returned, and a
            // notice is not taken away while it is; so it is said to be over first.
            state = .ready
            indicator.show(message: "辨識失敗", tone: .warning)
            hideIndicator(after: 3)
        }
    }

    /// Puts a sentence in the history, and keeps it on disk if the person has asked for that.
    private func record(
        _ text: String, reachedCursor: Bool, recognised: String, result: AnnotatedText
    ) {
        let now = Date()
        history.add(
            text, at: now, reachedCursor: reachedCursor, recognised: recognised, result: result)
        keeper.keep(
            KeptSentence(
                date: now, text: text, recognised: recognised, reachedCursor: reachedCursor,
                engine: model, mode: mode.rawValue, profile: profile, result: result))
    }

    /// Why a recording could not begin, in words that say what to do next.
    static func reason(forRecording error: Error) -> String {
        guard let recording = error as? AudioRecorder.RecordingError else {
            return "無法錄音，請再按一次"
        }
        switch recording {
        case .permissionDenied:
            return "沒有麥克風權限，請到系統設定開啟"
        case .noInputDevice:
            return "找不到麥克風，請確認輸入裝置後再按一次"
        case .cannotConvert, .engineFailed:
            return "麥克風沒有啟動，請再按一次"
        }
    }

    /// Whether opening a System Settings pane would fix this.
    static func isPermissionProblem(_ error: Error) -> Bool {
        if case TextInserter.InsertionError.notTrusted = error { return true }
        return false
    }

    /// Turns an insertion failure into something the person can act on.
    ///
    /// The ways insertion fails need different responses, and the raw error
    /// says so only in English and only in terms of the API. The first case is by far the
    /// most common and the least guessable: macOS keys Accessibility to the signing
    /// identity, an ad-hoc signed build gets a new identity every time it is rebuilt, and so
    /// a grant given yesterday silently stops applying today with nothing on screen to say
    /// why.
    static func reason(for error: Error) -> String {
        guard let insertion = error as? TextInserter.InsertionError else {
            return "\(error)"
        }
        switch insertion {
        case .notTrusted:
            return
                "沒有輔助使用權限。重新建置過的 app 在 macOS 眼中是新的程式，之前授權過的不算，要到「系統設定 → 隱私權與安全性 → 輔助使用」重新勾選。文字已複製到剪貼簿。"
        case .secureField:
            return "現在正在輸入密碼，SayingType 不會往密碼欄打字。文字已複製到剪貼簿。"
        case .everyMethodFailed:
            return "寫不進目前的欄位，也送不出貼上。文字在剪貼簿裡，手動貼上即可。"
        }
    }

    private func currentPipeline() throws -> Pipeline {
        // Looked at before every sentence, so that a rule somebody has just written is in
        // force in the next thing they say. They used to have to quit and open the app
        // again. Taken before the files are read: one saved while they are being read
        // is then seen the next time.
        let stamp = PersonalFilesStamp(
            dictionary: UserLocations.dictionaryDirectory, rules: UserLocations.rulesDirectory)
        if let pipeline, pipeline.mode == mode {
            if stamp == pipelineStamp { return pipeline }
            Self.log.notice("a personal file changed; reading them again")
        }
        let built = try Configuration.loadPipeline(
            mode: mode, profile: profile, enabledRules: settings.enabledRules)
        pipeline = built
        pipelineStamp = stamp
        // How many, and no more: enough to tell from the log whether a person's own
        // files were read at all.
        Self.log.notice(
            """
            the pipeline has \(built.resolver.dictionary.entries.count) terms and \
            \(built.ruleEngine.ruleSet.active.count) rules
            """)
        let problems = built.problems.map(\.description)
        if problems != status.personalFileProblems {
            status.personalFileProblems = problems
            owesFileWarning = !problems.isEmpty
            // The file's name and no more. What is wrong with it quotes the file, and a
            // person's rules and terms are made of their own words.
            for problem in built.problems {
                Self.log.error(
                    """
                    left out a personal \(problem.kind.rawValue, privacy: .public) file: \
                    \(problem.file, privacy: .public)
                    """)
            }
            onStateChange?(state)
        }
        return built
    }

    /// Takes a notice away after it has been read.
    ///
    /// Only the notice it was asked about. A press made while "cancelled" is still showing
    /// starts a recording in the same panel, and the timer left over from the notice must
    /// not take that away half a second into the sentence; nor may an earlier notice's
    /// timer cut a later notice short.
    ///
    /// - Parameter rising: whether it goes by rising as it fades, which is how the word
    ///   that a sentence went in leaves.
    private func hideIndicator(after seconds: Double, rising: Bool = false) {
        notices += 1
        let mine = notices
        DispatchQueue.main.asyncAfter(deadline: .now() + seconds) { [weak self] in
            guard let self, self.notices == mine else { return }
            guard self.state != .recording, self.state != .thinking else { return }
            // Not out of the hand of somebody who is moving it.
            if self.indicator.isHeld {
                self.hideIndicator(after: 0.5, rising: rising)
                return
            }
            if rising {
                self.indicator.leave()
            } else {
                self.indicator.hide()
            }
        }
    }
    private var notices = 0
}
