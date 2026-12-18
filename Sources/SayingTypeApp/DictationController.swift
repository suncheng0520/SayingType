import AppKit
import AppleSpeechEngine
import Foundation
import Qwen3ASREngine
import SayingTypeCore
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

    enum State: Equatable {
        case loading
        case ready
        case recording
        case thinking
        case failed(String)
    }

    private(set) var state: State = .loading {
        didSet {
            // Written down, because the indicator shows a failure for six seconds and
            // then it is gone, and "it said the engine cannot be used" is all that is left
            // to go on. The reason is an error's description, never anything dictated.
            if case .failed(let reason) = state {
                Self.log.error("failed: \(reason, privacy: .public)")
            }
            onStateChange?(state)
        }
    }
    private static let log = Logger(subsystem: "dev.sayingtype.SayingType", category: "app")
    var onStateChange: ((State) -> Void)?

    var mode: Mode = .correct
    var profile = "writing" {
        didSet { pipeline = nil }
    }
    /// Models offered in the menu, with what each costs.
    ///
    /// Large v3 turbo is the default on measurement: on a real voice it made a third fewer
    /// character errors than `small` for a third of a second more per sentence. `small`
    /// stays for machines where 1.5 GB or that third of a second is too much, and `base`
    /// for the same reason again, though on the same voice it got most characters wrong.
    /// The full large-v3 is gone: no more accurate than turbo and nine times slower.
    /// `WhisperKitEngine.defaultModel` has the figures. One voice was measured, so the
    /// ranking may differ for another, which is why the choice is offered rather than fixed.
    ///
    /// Qwen3-ASR is a different engine, not another Whisper. On the same voice it was as
    /// accurate as turbo within what twenty-five sentences can show and took a quarter of
    /// the time, 0.23 s against 0.87 s. It is offered and not yet the default because it is
    /// new here: nobody has dictated a day's work with it. `Qwen3ASREngine` has the rest.
    static let offeredModels: [(name: String, title: String)] = [
        (appleSpeech, "Apple 內建 · 繁體中文 · 不下載模型"),
        (WhisperKitEngine.defaultModel, "Large v3 turbo · 1.5 GB · recommended"),
        (Qwen3ASREngine.engineName, "Qwen3-ASR 1.7B · 2.5 GB · fastest"),
        ("openai_whisper-small", "Small · 477 MB · lighter, less accurate"),
        ("openai_whisper-base", "Base · 146 MB · fastest, least accurate"),
    ]

    /// Selects the system recogniser rather than a Whisper model.
    ///
    /// Offered because Whisper is not right for everyone: it is trained on a hundred
    /// languages at once and invents fluent text when unsure, where the system recogniser is
    /// trained on this variety and returns less, or nothing. For a tool that promises to
    /// write what was said, returning nothing is the better failure.
    static let appleSpeech = "apple-speech"

    /// Stored for the same reason as the trigger: with two engines to compare, a model
    /// someone had to pick again after every launch is not a choice.
    var model = WhisperKitEngine.defaultModel {
        didSet {
            guard model != oldValue else { return }
            UserDefaults.standard.set(model, forKey: "model.name")
            engine = nil
            Task { await loadModel() }
        }
    }

    /// The model last chosen from the menu, while the menu still offers it. A name a later
    /// build has dropped falls back to the default, so the app is never left loading
    /// something nobody can select or deselect.
    static func storedModel() -> String {
        let stored = UserDefaults.standard.string(forKey: "model.name")
        return offeredModels.map(\.name).first { $0 == stored } ?? WhisperKitEngine.defaultModel
    }

    /// Whether to show what was dictated after every utterance.
    ///
    /// On by default, and it should stay that way until insertion is trustworthy. A person
    /// cannot tell a misheard word from a failed insertion without seeing the text, and
    /// without that they also cannot get back a sentence that went nowhere.
    var showsResults = true

    /// Whether to show the words in the indicator while they are being said.
    ///
    /// On unless turned off, and only with an engine quick enough to be asked several
    /// times a second; see `TranscriptionEngine.previewsWhileSpeaking`. What is shown is a
    /// preview. The text typed at the cursor is still recognised once, from the whole
    /// recording, after the key is released.
    var showsLivePreview = UserDefaults.standard.object(forKey: "preview.live") as? Bool ?? true {
        didSet { UserDefaults.standard.set(showsLivePreview, forKey: "preview.live") }
    }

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
    private let recorder = AudioRecorder()
    private let indicator = RecordingIndicator()
    private let results = ResultPanel()
    private var engine: (any TranscriptionEngine)?
    private var pipeline: Pipeline?
    private var levelTimer: Timer?
    private var policy = PushToTalkPolicy(style: .toggle)

    /// What starts and ends a dictation.
    enum Trigger: Equatable {
        /// Hold right Command for half a second, speak, let go.
        case holdRightCommand
        /// A key with modifiers: press to start, press again to stop.
        case chord(PushToTalkHotkey.Shortcut)
    }

    /// The triggers offered in the menu, the default first.
    static let offeredTriggers: [(trigger: Trigger, title: String)] =
        [(.holdRightCommand, "按住\(ModifierHoldMonitor.keyTitle)說話，放開結束")]
        + PushToTalkHotkey.Shortcut.offered.map {
            (.chord($0.shortcut), "\($0.title)・按一下開始，再按一下結束")
        }

    /// Changeable from the menu. Stored so it survives a relaunch, because a shortcut
    /// someone had to pick again after every build is not a setting.
    var trigger: Trigger = .holdRightCommand {
        didSet {
            guard trigger != oldValue else { return }
            let defaults = UserDefaults.standard
            switch trigger {
            case .holdRightCommand:
                defaults.set("hold.rightCommand", forKey: "trigger.kind")
            case .chord(let shortcut):
                defaults.set("chord", forKey: "trigger.kind")
                defaults.set(Int(shortcut.keyCode), forKey: "shortcut.keyCode")
                defaults.set(Int(shortcut.modifiers), forKey: "shortcut.modifiers")
            }
            registerTrigger()
        }
    }

    /// Holding right Command unless a chord was chosen from the menu since this trigger
    /// existed. A chord stored by an earlier build was only ever the fallback to a default
    /// that has now changed, so it does not count as a choice.
    static func storedTrigger() -> Trigger {
        let defaults = UserDefaults.standard
        guard defaults.string(forKey: "trigger.kind") == "chord",
            defaults.object(forKey: "shortcut.keyCode") != nil
        else { return .holdRightCommand }
        return .chord(
            PushToTalkHotkey.Shortcut(
                keyCode: UInt32(defaults.integer(forKey: "shortcut.keyCode")),
                modifiers: UInt32(defaults.integer(forKey: "shortcut.modifiers"))
            ))
    }

    /// True while right Command is the chosen trigger but cannot be watched yet, because
    /// Accessibility has not been granted. The default chord stands in until it is, so
    /// there is never a moment when no key starts a dictation.
    private(set) var isWaitingForHoldPermission = false
    private var holdRetry: Timer?
    private var recordingStartedAt: TimeInterval = 0
    private var runawayTimer: Timer?

    /// A latched recording has nothing holding it open, so a forgotten one would record until
    /// the disk filled. Two minutes is past any plausible single dictation and well short of
    /// anything alarming.
    private static let maximumRecording: TimeInterval = 120

    /// The last thing written, so the menu can offer to copy it if insertion went astray.
    private(set) var lastResult: String?
    /// Enough of the last utterance to put the panel back on screen on request. Someone who
    /// dismissed it, or who was looking elsewhere when it appeared, should not have to say
    /// the sentence again to find out what happened to it.
    private var lastRecognised: String?
    private var lastAnnotated: AnnotatedText?
    private var lastOutcome: ResultPanel.Outcome?

    var hasLastResult: Bool { lastAnnotated != nil }

    /// What was dictated since the app was launched, for the menu. Not saved anywhere;
    /// see `DictationHistory`.
    private(set) var history = DictationHistory()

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
        indicator.show(message: "已複製到剪貼簿")
        hideIndicator(after: 1.2)
    }

    func clearHistory() {
        history.clear()
        onStateChange?(state)
    }

    private func remember(
        recognised: String, result: AnnotatedText, outcome: ResultPanel.Outcome
    ) {
        lastRecognised = recognised
        lastAnnotated = result
        lastOutcome = outcome
        if showsResults {
            results.show(recognised: recognised, result: result, outcome: outcome)
        }
    }

    /// One line saying how to dictate with whichever trigger is live right now.
    var triggerHint: String {
        if holdMonitor.isRunning {
            return "按住\(ModifierHoldMonitor.keyTitle)說話，放開結束"
        }
        let chord = hotkey.shortcut?.description ?? PushToTalkHotkey.Shortcut.default.description
        if isWaitingForHoldPermission {
            return "\(ModifierHoldMonitor.keyTitle)需要輔助使用權限，暫時用 \(chord)"
        }
        return "按 \(chord) 開始，再按一次結束"
    }

    /// How to end the recording in progress, for the indicator.
    private var endingHint: String {
        if holdMonitor.isRunning { return "放開\(ModifierHoldMonitor.keyTitle)結束" }
        let chord = hotkey.shortcut?.description ?? PushToTalkHotkey.Shortcut.default.description
        return "\(chord) 結束"
    }

    // MARK: - Lifecycle

    func start() {
        trigger = Self.storedTrigger()
        registerTrigger()
        guard !isFailed else { return }
        results.onOpenSettings = { Permissions.openSettings(for: .accessibility) }
        results.onInsertAgain = { text in
            // The panel never takes focus, so the insertion point is still wherever the
            // person was typing when they pressed the button.
            try? TextInserter.insert(text)
        }
        // Changing the model loads it. The same model has to be asked for.
        let stored = Self.storedModel()
        if stored == model {
            Task { await loadModel() }
        } else {
            model = stored
        }
    }

    func stop() {
        holdRetry?.invalidate()
        holdRetry = nil
        holdMonitor.stop()
        hotkey.unregister()
        cancelKey.unregister()
        previewTask?.cancel()
        previewTask = nil
        policy.reset()
        runawayTimer?.invalidate()
        levelTimer?.invalidate()
        recorder.stop()
        indicator.hide()
        results.hide()
    }

    private func loadModel() async {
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
            self.engine = engine
            state = .ready
        } catch is TimedOut {
            state = .failed(
                model == Self.appleSpeech
                    ? "系統語音辨識沒有回應。可能是尚未允許「語音辨識」權限，"
                        + "或繁體中文的離線語音資料還沒下載完成。"
                    : "模型載入逾時。"
            )
        } catch {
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
        hotkey.unregister()
        holdMonitor.stop()
        holdRetry?.invalidate()
        holdRetry = nil
        isWaitingForHoldPermission = false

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
                    self.onStateChange?(self.state)
                }
            }
        }
    }

    private func startHoldMonitor() -> Bool {
        do {
            try holdMonitor.start(
                onStart: { [weak self] in self?.beginRecording() ?? false },
                onStop: { [weak self] in self?.endRecording() },
                onCancel: { [weak self] in self?.cancelRecording() }
            )
            return true
        } catch {
            return false
        }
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
            state = .failed("無法註冊快捷鍵 \(shortcut.description)，可能已被其他程式佔用。")
        }
    }

    private func keyWentDown() {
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
            indicator.setStatus("聽寫中・再按一次結束")
        case .start, .ignore:
            break
        }
    }

    @discardableResult
    private func beginRecording() -> Bool {
        guard state == .ready else {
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
                indicator.show(message: "引擎無法使用：\(reason.prefix(60))")
                hideIndicator(after: 6)
            case .ready, .recording:
                break
            }
            return false
        }
        do {
            try recorder.start()
        } catch {
            // Said, and then forgotten. This used to be recorded as the engine having
            // failed, which nothing ever cleared, so one press made in the second that
            // headphones were connecting left every later press answering "the engine
            // cannot be used" until the app was relaunched. A microphone that would not
            // start is a fact about this moment. The next press tries again.
            indicator.show(message: Self.reason(forRecording: error))
            hideIndicator(after: 2.5)
            return false
        }
        state = .recording
        recordingStartedAt = ProcessInfo.processInfo.systemUptime
        try? cancelKey.register(
            .escape,
            onPress: { [weak self] in self?.cancelRecording() },
            onRelease: {}
        )
        let previewing = showsLivePreview && canPreview
        indicator.show(ending: endingHint, previewing: previewing)
        if previewing { startPreview() }
        levelTimer = Timer.scheduledTimer(withTimeInterval: 0.05, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                self.indicator.update(peak: self.recorder.recentPeak())
                // Elapsed time only once latched. While the key is held the hand already
                // knows how long it has been; with the key released it does not.
                if self.policy.phase == .latched {
                    let seconds = Int(
                        ProcessInfo.processInfo.systemUptime - self.recordingStartedAt)
                    self.indicator.setStatus(
                        "聽寫中 \(seconds / 60):\(String(format: "%02d", seconds % 60))"
                            + "・再按一次結束・Esc 取消")
                }
            }
        }
        runawayTimer = Timer.scheduledTimer(
            withTimeInterval: Self.maximumRecording, repeats: false
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self, self.state == .recording else { return }
                self.endRecording()
            }
        }
        return true
    }

    /// Throws away the recording in progress. Nothing is transcribed, nothing is inserted,
    /// nothing reaches the clipboard and no panel appears.
    private func cancelRecording() {
        guard state == .recording else { return }
        stopCapture()
        _ = recorder.stop()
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
        cancelKey.unregister()
        levelTimer?.invalidate()
        levelTimer = nil
        runawayTimer?.invalidate()
        runawayTimer = nil
    }

    private func endRecording() {
        guard state == .recording else { return }
        stopCapture()

        let samples = recorder.stop()
        // Anything this short is a stray keypress rather than speech.
        let seconds = Double(samples.count) / AudioRecorder.sampleRate
        guard seconds > 0.3 else {
            indicator.hide()
            state = .ready
            return
        }

        state = .thinking
        // The words stay on screen while the real answer is worked out.
        indicator.setStatus("辨識中…")

        // The frontmost application is captured now, before any of our own windows could
        // change it, both for the per-app profile later and so insertion goes to the right
        // place.
        let target = TextInserter.frontmostApplication

        Task { await self.finish(samples: samples, target: target) }
    }

    private func finish(samples: [Float], target: String?) async {
        defer {
            indicator.hide()
            if case .thinking = state { state = .ready }
        }
        guard let engine else { return }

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
                remember(
                    recognised: transcript.text,
                    result: result,
                    outcome: .nothingHeard(reason: Self.silenceReason(samples: samples))
                )
                return
            }
            lastResult = text

            do {
                try TextInserter.insert(text)
                history.add(text, at: Date(), reachedCursor: true)
                remember(recognised: transcript.text, result: result, outcome: .inserted)
            } catch {
                history.add(text, at: Date(), reachedCursor: false)
                // The sentence must not be lost. Insertion fails for reasons a person can act
                // on, such as focus sitting on something that takes no text, so the result
                // goes to the clipboard and the panel says where it went.
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(text, forType: .string)
                // Shown whatever the panel setting is: a sentence that did not reach the
                // cursor is exactly the case someone needs to see.
                lastRecognised = transcript.text
                lastAnnotated = result
                lastOutcome = .copiedBecauseInsertionFailed(
                    reason: Self.reason(for: error),
                    needsPermission: Self.isPermissionProblem(error)
                )
                presentLastResult()
            }
        } catch {
            indicator.show(message: "辨識失敗")
            hideIndicator(after: 3)
        }
    }

    /// Turns an insertion failure into something the person can act on.
    ///
    /// The three ways insertion fails need three different responses, and the raw error
    /// says so only in English and only in terms of the API. The first case is by far the
    /// most common and the least guessable: macOS keys Accessibility to the signing
    /// identity, an ad-hoc signed build gets a new identity every time it is rebuilt, and so
    /// a grant given yesterday silently stops applying today with nothing on screen to say
    /// why.
    /// Separates the two unrelated faults that both look like "nothing was heard".
    ///
    /// Either the microphone delivered no signal, in which case the loudest sample in the
    /// whole recording is near zero and the problem is a permission, a muted input or the
    /// wrong device; or it delivered sound the recogniser made nothing of, which is a
    /// different problem entirely. Without the level there is no way to tell them apart, and
    /// they have no fix in common.
    static func silenceReason(samples: [Float]) -> String {
        let seconds = Double(samples.count) / AudioRecorder.sampleRate
        let peak = samples.reduce(Float(0)) { max($0, abs($1)) }
        let duration = String(format: "%.1f", seconds)
        if peak < 0.004 {
            return
                "錄到 \(duration) 秒，但幾乎沒有聲音訊號（峰值 \(String(format: "%.4f", peak))）。"
                + "可能是沒有麥克風權限、輸入裝置選錯，或該裝置靜音。"
        }
        if peak < 0.03 {
            return
                "錄到 \(duration) 秒，訊號很微弱（峰值 \(String(format: "%.3f", peak))）。"
                + "可能離麥克風太遠，或輸入音量太低。"
        }
        return
            "錄到 \(duration) 秒、音量正常（峰值 \(String(format: "%.2f", peak))），"
            + "但辨識結果是空的。"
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

    static func reason(for error: Error) -> String {
        guard let insertion = error as? TextInserter.InsertionError else {
            return "\(error)"
        }
        switch insertion {
        case .notTrusted:
            return "沒有輔助使用權限。重新建置過的 app 在 macOS 眼中是新的程式，之前授權過的不算，要到「系統設定 → 隱私權與安全性 → 輔助使用」重新勾選。"
        case .noFocusedElement:
            return "前景 app 沒有任何欄位有鍵盤焦點。先點一下要輸入的地方再講。"
        case .secureField:
            return "焦點在密碼欄，或那個欄位不願說明自己是什麼，SayingType 不會往可能是密碼欄的地方打字。"
        case .everyMethodFailed:
            return "前景 app 既不接受直接寫入也不接受貼上。文字在剪貼簿裡，手動貼上即可。"
        }
    }

    private func currentPipeline() throws -> Pipeline {
        if let pipeline, pipeline.mode == mode { return pipeline }
        let built = try Configuration.loadPipeline(mode: mode, profile: profile)
        pipeline = built
        return built
    }

    private func hideIndicator(after seconds: Double) {
        DispatchQueue.main.asyncAfter(deadline: .now() + seconds) { [weak self] in
            self?.indicator.hide()
        }
    }
}
