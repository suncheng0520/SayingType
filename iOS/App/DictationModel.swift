import AVFoundation
import AppleSpeechEngine
import Observation
import Qwen3ASREngine
import SayingTypeCore
import SayingTypePhone
import UIKit
import os

/// What the phone app is doing, for its one screen to show, and what joins the button to
/// the microphone, the engine and the text pipeline.
///
/// What a tap means is `PhoneDictation`'s to say, and what is done to the text is
/// `Pipeline`'s, the same one the Mac runs with the same dictionary and rules. What is
/// done with a request from the keyboard's key is `KeyAnswer`'s to say, and whether a
/// recording that key began goes on is `KeyWatch`'s. This only carries out what they
/// decide.
///
/// **Nothing here leaves the phone, and nothing is written to disk unasked.** The sound is
/// held in memory and dropped when it has been recognised; the sentences are a list in
/// memory, gone when the app is; the log has counts, kinds and codes and never a word.
/// Three things are written. One is the sentence that answers a press of the keyboard's
/// microphone key, for the keyboard that pressed it and for a few seconds; see
/// `HandoffStore`. Another is a word the person teaches, at their press of 加入字典,
/// in the one file of their dictionary folder that is the app's to write; see
/// `TaughtTerms`. The third holds no word: how loud the voice is, a number in a file of
/// eight bytes, while the app listens for the keyboard and no longer; see below.
///
/// **A person's own dictionary and rules are looked at before every sentence** and read
/// again when they have changed, as on the Mac, so a file put there over the cable and a
/// word just taught are both in force in the next thing said.
///
/// **The microphone is open only for a sentence.** The app's own button opens it, or the
/// keyboard's key while the app stands by behind its window (`Standby`). A recording the
/// key began is closed by a second press, by the keyboard leaving its field, by the
/// keyboard going quiet for three seconds, by the limit and by an interruption; and a
/// request to stop is obeyed whenever a recording is in hand, window or no window. A
/// trial build that asked for the window first left the microphone open for two minutes;
/// `docs/measurements.md` section 56.
///
/// **With the app not standing by, the keyboard's key brings the app to the front for
/// one sentence, and the app goes back by itself**: a trip. What is done at each moment
/// of one is `Trip`'s to say, which app to go back to is `HostApp`'s to learn and to
/// keep to itself, and this carries them out. The microphone is asked for first, in
/// front, where the app's own screen shows it; the window once it listens; and the app
/// leaves only with both. **The address the keyboard opens the app by means nothing
/// here**: it is one more "look", and what is acted on is the request in the folder.
/// A recording that came this way has no keyboard watching it at first. Every way a
/// recording closes holds for it, and one more: once the app has left the front, a
/// keyboard has `KeyWatch.longestUntaken` to say that it is there for it, or it is
/// ended and its sentence stays here; section 71.
///
/// **While it listens for the keyboard it says how loud the voice is, and only then**:
/// a number, twenty times a second, where the keyboard reads it and nobody else can, so
/// that the ring round the keyboard's button moves with the voice (`LoudnessLine`,
/// `VoiceRing`). No sound crosses. The number is never logged and none is kept: each
/// takes the last one's place in eight bytes of a file the two programs map, which
/// says nothing and is removed at every way a recording ends.
///
/// **Which recogniser writes a sentence is `ModelUse`'s to say, and `ModelRunner` carries
/// it out.** The built-in one, unless a person chose the model and its files are on the
/// phone; and then the built-in one still writes whatever the model does not, from the
/// same sound. Somebody who never chose has no model made: `PhoneModel.make` is called
/// by the runner alone, when it carries out a load, and no load is asked for until then.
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
        /// What the engine wrote, in whatever script it writes.
        let recognised: String
        /// What was heard, as it is shown under the sentence. Nil when no word of it was
        /// changed.
        let heard: String?
        /// How long the recording was, and how long the engine took, in seconds.
        let recorded: TimeInterval
        let took: TimeInterval
        /// Which recogniser wrote it.
        var writer = Recogniser.builtIn
        /// Why the built-in one wrote it though the model was chosen, in the words the
        /// card says it in: how the model's files stood then is part of them. Nil when
        /// the recogniser that was chosen wrote it.
        var builtInBecause: String?
    }

    /// How much is in force, for whoever wants to see that their own files were read.
    struct PipelineFacts: Equatable {
        /// Terms and rules, the shipped ones and the person's own together.
        var terms: Int
        var rules: Int
        /// The person's own files that were read, and those left out as unusable.
        var ownFiles: Int
        var leftOut: Int
    }

    /// A lesson just kept, for the sentence it was taught from to show.
    struct Taught: Equatable {
        let sentence: Int
        let heard: String
        let meant: String
        /// The sentence as it is written now, when that is not how it was written.
        let rewritten: String?
    }

    private static let log = Logger(subsystem: "dev.sayingtype.SayingType", category: "phone")
    /// A recording shorter than this is a slip of the thumb and not speech.
    private static let shortest: TimeInterval = 0.3
    private static let capacity = 100

    private(set) var dictation = PhoneDictation()
    private(set) var engineStatus: EngineStatus = .preparing {
        // Whether a request to begin would be listened to is part of what the keyboard
        // is told.
        didSet { if engineStatus != oldValue { sayState() } }
    }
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
    /// Nil when there is no pipeline.
    private(set) var pipelineFacts: PipelineFacts?
    /// The words taught on this phone, as its list shows them.
    private(set) var taught: [TaughtTerms.Kept] = []
    private(set) var lastTaught: Taught?
    /// The folder shared with the keyboard, or nil when this build has none.
    let sharedFolder = SharedContainer.directory()
    /// The window that keeps the app within the keyboard's reach.
    let standby = Standby()
    /// Which recogniser a person chose, and whether a sentence keeps its full stop.
    private(set) var recogniser = PhoneSettings(defaults: .standard).recogniser
    private(set) var endsWithFullStop = PhoneSettings(defaults: .standard).endsWithFullStop
    /// How the model's files stand, when last looked. Not looked at all for somebody
    /// who has not chosen it and has not opened the sheet where it is.
    private(set) var modelFiles = ModelFilesStanding.notLooked
    /// Whether the model may be chosen and loaded: only with every file of it read and
    /// found to be the file it should be.
    var modelIsOnThePhone: Bool { modelFiles == .whole }
    /// Whether anything of the model is on the phone to be deleted.
    private(set) var modelCanBeDeleted = false
    private(set) var isDeletingTheModel = false
    private(set) var deletingFailed = false
    /// The app took the choice of the model back at a launch, because the run before
    /// ended while loading it. Until a person chooses again.
    private(set) var modelWasTakenBack = false
    /// And that launch was this one.
    private(set) var modelWasTakenBackNow = false
    /// Where the model stands, for the screen: a copy of the runner's.
    private(set) var modelUse = ModelUse()

    @ObservationIgnored private let recorder: any Microphone = DictationModel.microphone()
    @ObservationIgnored private let engine: any TranscriptionEngine = DictationModel.builtIn()
    @ObservationIgnored private let settings = PhoneSettings(defaults: .standard)
    @ObservationIgnored private let runner = ModelRunner(
        make: { PhoneModel.make() }, memoryLeft: { PhoneModel.memoryLeft },
        markLoad: { DictationModel.markLoad($0) })
    @ObservationIgnored private var looksForTheModel = false
    @ObservationIgnored private var hasMadeRoom = false
    /// The reading of the model's files, while one is under way.
    @ObservationIgnored private var reading: Task<Void, Never>?
    /// How long the sentence in hand may take, when the model is to write it: said to
    /// the keyboard while it is recognised, so that it waits that long and no longer.
    @ObservationIgnored private var mayTake: TimeInterval?
    @ObservationIgnored private var pipeline: Pipeline?
    /// What the person's own files looked like when the pipeline was last built.
    @ObservationIgnored private var pipelineStamp: PersonalFilesStamp?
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
    /// The press of the keyboard's key that the sentence in hand answers. Nil when the
    /// app's own button began it, when the keyboard has gone, and when nothing is in hand.
    @ObservationIgnored private var keyPress: UUID?
    @ObservationIgnored private var keyAskedAt: TimeInterval = 0
    /// Asks `KeyWatch` about a recording the key began. See `watchTheKey`.
    @ObservationIgnored private var keyClock: Timer?
    /// The microphone would not open for this press, said to the keyboard until then.
    @ObservationIgnored private var refusal: (press: UUID, until: Date)?
    /// The sentence left in the shared folder and not yet removed from it by this app.
    @ObservationIgnored private var left: (id: UUID, answers: UUID)?
    @ObservationIgnored private var handoverTime = UIBackgroundTaskIdentifier.invalid
    /// Where the keyboard reads how loud the voice is. There only while a recording its
    /// key asked for is in hand.
    @ObservationIgnored private var loudness: LoudnessLine?
    /// The trip under way, or the last one made: for the screen while its recording is
    /// in front, and for whoever is trying the build to read back. In memory, and it
    /// has no room for which app.
    private(set) var trip: Trip?
    /// A request for a trip that waits for the app to be in front and ready. Out of
    /// the folder and good for as long as it is fresh; `KeyAnswer.longestTrip`.
    @ObservationIgnored private var waitingTrip: KeyRequest?
    /// Looks at the trip again, ten times a second while there is one to look at.
    @ObservationIgnored private var tripClock: Timer?
    /// The press whose recording came by a trip and that no keyboard has taken yet,
    /// with the number the keyboard that pressed gave for the app it was in.
    @ObservationIgnored private var untaken: (press: UUID, host: Int32?)?
    /// When the app stopped being the one in front, or nil while it is.
    @ObservationIgnored private var leftFrontAt: TimeInterval?
    /// Which app the keyboard was in, and the ways back to it.
    @ObservationIgnored private let host = HostApp()
    /// Says what the app is doing once a second while it is in front, so that a
    /// keyboard in a field of the app's own knows where it is.
    @ObservationIgnored private var frontBeat: Timer?

    private var signal: KeySignal? { sharedFolder.map { KeySignal(directory: $0) } }
    private var isRecording: Bool {
        dictation.phase == .opening || dictation.phase == .listening
    }
    /// The recording in hand is the one the trip began.
    private var isTripsRecording: Bool {
        guard let trip, isRecording else { return false }
        return keyPress == trip.press
    }
    private var isInFront: Bool { UIApplication.shared.applicationState == .active }
    /// What the keyboard is told. **Not the application's word alone**: at the moment
    /// the app is told it is leaving, the application object still says it is in
    /// use, and a keyboard that read that waited half a second more before it took a
    /// trip's recording; seen in a simulator, `docs/measurements.md` section 71.
    private var saysItIsInFront: Bool { leftFrontAt == nil && isInFront }

    /// The trip whose recording is in hand, for the screen to show in place of the
    /// list and the round button: nothing there may look like the way to finish.
    var tripOnScreen: Trip? { isTripsRecording ? trip : nil }

    var limit: TimeInterval { PhoneDictation.usualLimit }

    init() {
        // Before anything is said to the runner, which loads the model as soon as the
        // app is on the screen: a load that ended the last run is not begun again by
        // itself. `PhoneSettings.takeBack` has why.
        let mark = PhoneModel.loadMark
        if mark.isThere {
            if settings.takeBack(after: mark) {
                // In this run the built-in one, whatever the saved choice now reads:
                // a launch argument can state the choice over what is saved.
                recogniser = .builtIn
                modelWasTakenBack = true
                modelWasTakenBackNow = true
                Self.log.error(
                    "the last run ended while the model was loading: the built-in recogniser is chosen again and nothing is loaded"
                )
            } else {
                Self.log.notice(
                    "the mark of a load was there with the built-in recogniser chosen: taken away")
            }
        }
        if !modelWasTakenBack { modelWasTakenBack = settings.wasTakenBack }
        // And what the runner does with the model is in the log from the first of it:
        // that nothing was done is known by the log having no such line.
        runner.onChange = { [weak self] in
            guard let self, self.modelUse != self.runner.use else { return }
            self.modelUse = self.runner.use
        }
        runner.onEvent = { [weak self] in self?.record($0) }
    }

    // MARK: - Launch

    func start() async {
        guard !hasStarted else { return }
        hasStarted = true
        // For everybody, once: what the phone leaves an app that has loaded nothing is
        // what says whether a model would fit.
        let left = PhoneModel.memoryLeft.map { "\($0) MB" } ?? "not said"
        Self.log.notice("memory left to the app at launch: \(left, privacy: .public)")
        // Only where there is a models folder. Somebody who never had one gets none.
        if let isMarked = PhoneModel.store.markNotForBackup() {
            let word = isMarked ? "yes" : "no"
            Self.log.notice(
                "the models folder is marked as not for backup: \(word, privacy: .public)")
        }
        loadPipeline()
        watchForInterruptions()
        prepareToStandBy()
        beginWithTheModel()
        if let demo = Demo.text {
            // Drawn for a photograph: the system is asked nothing.
            if Demo.model != nil {
                // Who writes it is decided as on a phone, with stand-ins to write it.
                // The sound is silence made here. Said once the app is on the screen,
                // as a sentence at its own button would be.
                engineStatus = .ready
                while UIApplication.shared.applicationState != .active {
                    try? await Task.sleep(for: .milliseconds(50))
                }
                runner.cameToFront()
                await recognise(Demo.sound)
                return
            }
            let sentence = show(recognised: demo, recorded: 0, took: 0)
            engineStatus = .ready
            if Demo.screen == "kept", let sentence, let heard = Demo.heard,
                let meant = Demo.meant,
                case .ready(let lesson, _)? = trial(heard: heard, meant: meant, on: sentence)
            {
                // The one thing a photograph writes: a lesson, in the simulator's own
                // folder, as a press of 加入字典 would.
                _ = keep(lesson, taughtFrom: sentence)
            }
            if Demo.screen == "forgot", let heard = Demo.heard, let meant = Demo.meant {
                // And the one thing it takes out, as a swipe in the list would.
                _ = forget(TaughtTerms.Kept(heard: heard, meant: meant))
            }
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

    /// The built-in recogniser, which writes every sentence the model does not.
    private static func builtIn() -> any TranscriptionEngine {
        #if targetEnvironment(simulator)
            // A simulator has no recogniser, and nobody to say that one may listen. For a
            // photograph of what is done with the model, or of a trip, something stands
            // in for it and writes the sentence the photograph was given.
            if let text = Demo.text { return StandInRecogniser(text: text) }
        #endif
        return AppleSpeechEngine(language: "zh-TW")
    }

    /// What is listened with. **In a simulator, nothing**: a build for one has no
    /// microphone in it to open, whatever is pressed there (`Microphone`).
    private static func microphone() -> any Microphone {
        #if targetEnvironment(simulator)
            return NoMicrophone()
        #else
            return PhoneRecorder()
        #endif
    }

    /// Builds the pipeline from the shipped dictionary and rules and the person's own.
    private func loadPipeline() {
        // Taken before the files are read: one saved while they are being read is then
        // seen the next time. Kept whatever comes of the reading, so that a fault is
        // not met again before every sentence.
        pipelineStamp = PersonalFilesStamp(
            dictionary: UserLocations.dictionaryDirectory, rules: UserLocations.rulesDirectory)
        pipeline = nil
        pipelineFacts = nil
        readTaught()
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
                userRuleDirectory: UserLocations.rulesDirectory,
                enabledRules: settings.enabledRules
            )
            pipeline = loaded
            pipelineProblem = loaded.problems.first.map {
                "\($0.kind.rawValue)/\($0.file) 讀不進來，先略過它。"
            }
            let own =
                DictionaryLoader.files(in: UserLocations.dictionaryDirectory).count
                + RuleLoader.personalFiles(in: UserLocations.rulesDirectory).count
            let facts = PipelineFacts(
                terms: loaded.resolver.dictionary.entries.count,
                rules: loaded.ruleEngine.ruleSet.active.count,
                ownFiles: own - loaded.problems.count,
                leftOut: loaded.problems.count)
            pipelineFacts = facts
            // How many, and no more: a file's name is the person's own word for what
            // is in it, and what is wrong with a file quotes the file.
            Self.log.notice(
                """
                the pipeline has \(facts.terms) terms and \(facts.rules) rules; \
                \(facts.ownFiles) personal files read, \(facts.leftOut) left out
                """)
            if PhraseTable.shipped == nil {
                Self.log.error(
                    "the phrase table is not in the bundle; conversion is the system's alone")
            }
        } catch {
            pipelineProblem = "字典或規則讀不進來，辨識出來的文字不會校正。"
            Self.log.error("the pipeline did not load: \(Self.kind(of: error), privacy: .public)")
        }
    }

    /// Reads the person's own files again if they are not as they were when the
    /// pipeline was built: which there are, how large and of what date. Asked before
    /// every sentence, which costs a listing of two folders.
    func lookAtOwnFiles() {
        let stamp = PersonalFilesStamp(
            dictionary: UserLocations.dictionaryDirectory, rules: UserLocations.rulesDirectory)
        guard stamp != pipelineStamp else { return }
        Self.log.notice("a personal file changed; reading them again")
        loadPipeline()
    }

    private func readTaught() {
        // A file that cannot be read is said by the pipeline, which leaves it out.
        let entries = (try? TaughtTerms.entries(in: UserLocations.dictionaryDirectory)) ?? []
        taught = TaughtTerms.kept(in: entries)
    }

    // MARK: - The button

    func tap() {
        tapFeel.prepare()
        let isReady = engineStatus == .ready
        change { $0.tap(engineIsReady: isReady) }
    }

    /// Every change to what the button is doing goes through here, so that the window
    /// and the keyboard are told of each one before anything is done about it.
    private func change(_ body: (inout PhoneDictation) -> [PhoneDictation.Effect]) {
        var next = dictation
        let effects = body(&next)
        let phaseChanged = next.phase != dictation.phase
        dictation = next
        if phaseChanged {
            // Before the keyboard is told anything: what it reads the loudness in is
            // there by the time it hears that the app is listening, and says nothing
            // again by the time it hears that the app is not.
            switch next.phase {
            case .opening: beginLoudness()
            case .listening: break
            case .idle, .recognising: endLoudness()
            }
            // Nothing in hand answers a press. A sentence for the keyboard was left
            // before this, so that idle with nothing waiting means none is coming.
            if next.phase == .idle { keyPress = nil }
            standby.show(next.phase)
            sayState()
            // A recording begins: the model is loaded if it is wanted and is not. The
            // microphone does not wait for it.
            if next.phase == .opening { runner.recordingBegan() }
        }
        apply(effects)
    }

    /// The app is no longer on the screen. Without a reason the system accepts for
    /// listening in the background, the microphone goes with it; what was heard is
    /// recognised, and `Absence` says what is done if the engine is stopped as well.
    ///
    /// Standing by changes none of that. A recording begun on this screen ends when the
    /// screen is left, as it always did; one the keyboard's key begins is begun after
    /// the app has left, and this is not called for it.
    ///
    /// **A recording that came by a trip leaves with its window**, and only with it:
    /// the window is what shows, over the other app, that the app is listening, and
    /// from here `KeyWatch` gives a keyboard eight seconds to take it. Without the
    /// window it ends here like any other, and its sentence stays in the app.
    func leftTheScreen() {
        absence.left(
            sentenceInHand: dictation.phase == .listening || dictation.phase == .recognising,
            goesOnBehindWindow: isTripsRecording && standby.stands)
        noLongerInFront()
        if isTripsRecording, standby.stands {
            Self.log.notice("the app left the front with a trip's recording and its window")
            stepTrip()
        } else {
            if isTripsRecording {
                // No keyboard will be given it: the sentence stays here.
                keyPress = nil
                untaken = nil
                Self.log.notice(
                    "the app left the front with no window: a trip's recording ends here")
            }
            change { $0.interrupted() }
            stepTrip()
        }
        runner.leftTheFront()
    }

    /// Something of the system's is over the app, or it is on its way out.
    func isCovered() {
        noLongerInFront()
    }

    private func noLongerInFront() {
        frontBeat?.invalidate()
        frontBeat = nil
        guard leftFrontAt == nil else { return }
        leftFrontAt = ProcessInfo.processInfo.systemUptime
        // At once: a keyboard may take a recording only once the app is not in front.
        sayState()
    }

    /// The app is on the screen again.
    func returnedToScreen() {
        absence.returned()
        leftFrontAt = nil
        if frontBeat == nil {
            let timer = Timer(timeInterval: 1, repeats: true) { [weak self] _ in
                MainActor.assumeIsolated { self?.sayState(quietly: true) }
            }
            RunLoop.main.add(timer, forMode: .common)
            frontBeat = timer
        }
        sayState()
        // A trip that was waiting for the app to be in front.
        askAboutWaitingTrip()
        // Whoever put a file in over the cable comes here to see whether it was read.
        if hasStarted { lookAtOwnFiles() }
        lookForTheModel()
        runner.cameToFront()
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
                lastTaught = nil
                absence.sentenceBegan()
                Task { await self.openMicrophone(take: take) }
            case .discardRecording:
                stopClock()
                keyPress = nil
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
            if take == dictation.take, let keyPress {
                // For the keyboard that asked, which reads it a moment from now.
                refusal = (keyPress, Date().addingTimeInterval(3))
            }
            if error as? PhoneRecorder.Refusal == .notPermitted {
                // Said here, because the remark for a refusal cannot know which it was.
                change { $0.microphoneAnswered(take: take, opened: false) }
                if dictation.phase == .idle {
                    remark = "還沒允許使用麥克風。到「設定」→ SayingType 打開麥克風。"
                }
                return
            }
        }
        change { $0.microphoneAnswered(take: take, opened: opened) }
        guard opened else { return }
        guard dictation.phase == .listening, dictation.take == take else {
            // Given up while the answer was on its way here.
            await recorder.giveUp(take: take)
            return
        }
        let now = ProcessInfo.processInfo.systemUptime
        let waited = Int((now - asked) * 1000)
        if keyPress == nil {
            Self.log.notice("listening \(waited) ms after the tap")
        } else {
            let sinceKey = Int((now - keyAskedAt) * 1000)
            Self.log.notice("listening \(sinceKey) ms after the keyboard's request was taken")
        }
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
                let now = ProcessInfo.processInfo.systemUptime
                // For the ring round the keyboard's button, and only for a recording
                // its key asked for.
                if self.keyPress != nil { self.loudness?.say(Loudness(self.level, at: now)) }
                self.elapsed = now - self.listeningSince
                if self.elapsed >= self.limit {
                    Self.log.notice("the recording reached its limit")
                    self.change { $0.limitReached() }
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

    /// A recording begins. If the keyboard's key asked for it, the few bytes its ring
    /// reads the loudness in are made, saying nothing yet.
    private func beginLoudness() {
        endLoudness()
        guard keyPress != nil, let sharedFolder else { return }
        loudness = LoudnessLine.speaker(in: sharedFolder)
        if loudness == nil {
            Self.log.error("the loudness could not be said to the keyboard: its ring will not move")
        }
    }

    /// A recording is over, however it ended: nothing is said of the loudness any more,
    /// and what it was said in is gone.
    private func endLoudness() {
        loudness?.end()
        loudness = nil
    }

    // MARK: - Standing by for the keyboard

    /// Once, at launch. Nothing here puts the window up: that is the person's tap, or
    /// a trip once its microphone listens.
    private func prepareToStandBy() {
        // Nothing a keyboard asked of an app that was not running is acted on by one
        // that is, and no sentence left by the app that ran before waits for anybody.
        // **But one thing**: a trip, which is what started the app. It is taken like
        // any request, out of the folder before anything is done, and held to its age.
        var trip: (request: KeyRequest, age: TimeInterval)?
        if case .request(let request, let age)? = signal?.take(), request.what == .trip {
            trip = (request, age)
        }
        signal?.clear()
        removeLeftSentence()
        if let sharedFolder { LoudnessLine.clear(in: sharedFolder) }
        if let code = PhoneRecorder.settleSession() {
            Self.log.error("the audio session would not take its kind: \(code, privacy: .public)")
        }
        standby.onBeat = { [weak self] in self?.sayState(quietly: true) }
        standby.onChange = { [weak self] in
            guard let self else { return }
            if !self.standby.isUp, self.isRecording, self.keyPress != nil {
                // It goes on until it is stopped, cancelled or left unheld: the clock
                // that watches it is its own, and a stop needs no window.
                Self.log.notice("the window went while the app was listening for the keyboard")
            }
            self.sayState()
        }
        standby.onStanding = { [weak self] in
            guard let self else { return }
            // Asked to go is gone, for the model: what the window holds for it is given
            // back when the count runs out, whatever is still on the glass.
            if self.standby.stands {
                self.runner.windowWentUp()
            } else {
                self.runner.windowWentDown()
            }
        }
        standby.prepare()
        KeySignal.watch(.request) { [weak self] in
            MainActor.assumeIsolated { self?.requestArrived() }
        }
        sayState()
        if let trip { answer(trip.request, age: trip.age) }
    }

    /// The app was opened by its address. **That is nothing by itself**, as a "look"
    /// is nothing: any program on the phone can open an address, and whatever the
    /// address says is not read. What is acted on is a request in the shared folder.
    func addressOpened() {
        // A request that was there when the app started has been taken by then.
        if !requestArrived(), waitingTrip == nil, !isTripsRecording {
            Self.log.notice("the app's address was opened with no request waiting: nothing done")
        }
    }

    /// The person switched standing by on, with a tap.
    func standBy() {
        standby.start()
    }

    /// The person switched it off.
    func endStandingBy() {
        standby.end("switched off in the app")
    }

    /// Somebody said "look". That is nothing by itself, because any program on the phone
    /// can say it: what is acted on is a request in the shared folder, taken once, and
    /// what is done with it is `KeyAnswer`'s to say.
    ///
    /// - Returns: whether a request was found.
    @discardableResult
    private func requestArrived() -> Bool {
        guard let signal else { return false }
        switch signal.take() {
        case .nothing:
            return false
        case .stuck:
            Self.log.error("a request from the keyboard could not be removed: not acted on")
        case .request(let request, let age):
            answer(request, age: age)
        }
        return true
    }

    /// Does what `KeyAnswer` says of a request that was taken out of the folder.
    private func answer(_ request: KeyRequest, age: TimeInterval) {
        if request.what == .cancel, waitingTrip?.id == request.id {
            // Taken back by the keyboard that asked, before it began.
            waitingTrip = nil
            Self.log.notice("a trip that was waiting was taken back by the keyboard")
            return
        }
        let action = KeyAnswer.action(
            for: request.what, age: age, phase: dictation.phase,
            isStandingBy: standby.isUp, engineIsReady: engineStatus == .ready,
            isInFront: isInFront,
            fromOwnField: request.host == ProcessInfo.processInfo.processIdentifier)
        let what = request.what.rawValue
        switch action {
        case .beginTrip:
            beginTrip(request, pressedAgo: age)
        case .wait:
            if waitingTrip?.id != request.id {
                Self.log.notice("a trip was asked for; waiting to be in front and ready")
            }
            waitingTrip = request
            runTripClock()
        case .begin:
            removeLeftSentence()
            refusal = nil
            keyPress = request.id
            keyAskedAt = ProcessInfo.processInfo.systemUptime
            Self.log.notice("the keyboard's key asked for a sentence")
            tap()
            watchTheKey()
        case .finish:
            Self.log.notice("the keyboard's key ended the recording")
            tap()
        case .finishKeeping:
            // The field is no longer in front of anybody: the sentence stays here.
            keyPress = nil
            Self.log.notice("the keyboard left its field: the recording is ended and kept")
            tap()
        case .keep:
            keyPress = nil
            sayState()
            Self.log.notice("the keyboard left its field: the sentence on its way is kept")
        case .withdraw:
            if left?.answers == request.id { removeLeftSentence() }
        case .nothing(let reason):
            if waitingTrip?.id == request.id { waitingTrip = nil }
            Self.log.notice(
                "a request to \(what, privacy: .public) was not acted on: \(Self.words(for: reason), privacy: .public)"
            )
            sayState()
        }
    }
    // MARK: - A trip

    /// A trip that waits is asked about again: it begins when the app is in front and
    /// ready, and is dropped when it is too old to be what the person is waiting for.
    private func askAboutWaitingTrip() {
        guard let request = waitingTrip else { return }
        answer(request, age: Date().timeIntervalSince(request.date))
    }

    /// The app is in front, idle and ready, and a fresh request asked for a trip: the
    /// microphone first, and `Trip` says the rest.
    private func beginTrip(_ request: KeyRequest, pressedAgo: TimeInterval) {
        waitingTrip = nil
        removeLeftSentence()
        refusal = nil
        host.forget()
        standby.forgetProblem()
        keyPress = request.id
        untaken = (request.id, request.host)
        let now = ProcessInfo.processInfo.systemUptime
        keyAskedAt = now
        trip = Trip(press: request.id, host: request.host, pressedAgo: pressedAgo, at: now)
        let number = request.host == nil ? "no number" : "a number"
        Self.log.notice(
            "the keyboard's key asked for a trip \(Int(pressedAgo * 1000)) ms ago, with \(number, privacy: .public) for where it is"
        )
        tap()
        watchTheKey()
        runTripClock()
        stepTrip()
    }

    private func runTripClock() {
        guard tripClock == nil else { return }
        let timer = Timer(timeInterval: 0.1, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                self.askAboutWaitingTrip()
                self.stepTrip()
                if self.waitingTrip == nil, !self.isTripsRecording {
                    self.tripClock?.invalidate()
                    self.tripClock = nil
                }
            }
        }
        RunLoop.main.add(timer, forMode: .common)
        tripClock = timer
    }

    /// Looks at the trip again and carries out what `Trip` says.
    private func stepTrip() {
        guard var next = trip else { return }
        // Once it is over and its recording is no longer in hand there is nothing to
        // look at, and nothing of the record is read.
        guard next.isUnderWay || isTripsRecording else { return }
        let before = next
        let now = ProcessInfo.processInfo.systemUptime
        let facts = tripFacts(for: next)
        carryOut(next.step(facts, at: now), of: &next)
        guard next != before else { return }
        trip = next
        if before.isUnderWay, let outcome = next.outcome { tripEnded(outcome) }
    }

    private func tripFacts(for trip: Trip) -> Trip.Facts {
        let place: Trip.Place =
            switch UIApplication.shared.applicationState {
            case .active: .active
            case .inactive: .inactive
            case .background: .background
            @unknown default: .inactive
            }
        let isItsOwn = isRecording && keyPress == trip.press
        // The record is read only while there is a return to decide.
        let verdict = trip.isUnderWay ? host.look(said: trip.host) : trip.hostVerdict
        return Trip.Facts(
            place: place, isListening: isItsOwn && dictation.phase == .listening,
            recordingEnded: !isItsOwn, windowIsUp: standby.stands,
            windowIsPossible: standby.isPossible, windowFailed: standby.problem != nil,
            host: verdict, canLearnHost: host.canLearn,
            canOpenByIdentifier: host.canOpenByIdentifier, hasAddress: host.hasAddress)
    }

    private func carryOut(_ effects: [Trip.Effect], of trip: inout Trip) {
        for effect in effects {
            switch effect {
            case .putWindowUp:
                Self.log.notice("the trip's microphone is listening: asking for the window")
                standby.start(forATrip: true)
            case .goBack(let way):
                let press = trip.press
                host.open(way) { [weak self] in
                    // The call itself said no: the next way, without waiting.
                    guard let self, var next = self.trip, next.press == press else { return }
                    let now = ProcessInfo.processInfo.systemUptime
                    let before = next
                    let effects = next.answered(
                        way, obeyed: false, facts: self.tripFacts(for: next), at: now)
                    self.carryOut(effects, of: &next)
                    self.trip = next
                    if before.isUnderWay, let outcome = next.outcome { self.tripEnded(outcome) }
                }
            }
        }
    }

    /// The return is decided, one way or the other. What was known of the other app
    /// is dropped here, whatever became of the trip.
    private func tripEnded(_ outcome: Trip.Outcome) {
        host.forget()
        guard let trip else { return }
        let tried = trip.tried.map(\.rawValue).joined(separator: ", ")
        Self.log.notice(
            "the trip: \(Self.words(for: outcome), privacy: .public); tried \(tried.isEmpty ? "nothing" : tried, privacy: .public); the other app was \(String(describing: trip.hostVerdict), privacy: .public)"
        )
        // When each thing happened, and never which app: a trip holds no name.
        Self.log.notice("the trip, in ms: \(Self.times(of: trip), privacy: .public)")
        if outcome == .stayed(.noWindow), isTripsRecording {
            // With no window the recording cannot follow anybody out of the app. It is
            // the app's own from here: the ordinary screen, whose button ends it, and
            // the sentence on the list.
            keyPress = nil
            untaken = nil
            endLoudness()
            sayState()
        }
    }

    /// When each thing in a trip happened, in milliseconds after it began, for the log.
    private static func times(of trip: Trip) -> String {
        let all: [(String, TimeInterval?)] = [
            ("listening", trip.listeningAfter), ("window asked", trip.windowAskedAfter),
            ("window up", trip.windowUpAfter), ("app known", trip.hostKnownAfter),
            ("asked back", trip.askedBackAfter), ("left", trip.leftAfter),
        ]
        return all.map { name, after in
            "\(name) \(after.map { String(Int(($0 * 1000).rounded())) } ?? "never")"
        }.joined(separator: ", ")
    }

    /// 取消 on the trip's screen: the recording ends and its sentence stays here, as
    /// when the keyboard cancels. One that has heard nothing is given up.
    func cancelTrip() {
        guard isTripsRecording else { return }
        keyPress = nil
        untaken = nil
        Self.log.notice("a trip was cancelled in the app: the recording is ended and kept")
        tap()
    }

    /// What the app is doing, written where the keyboard reads it, with a "look".
    ///
    /// - Parameter quietly: with no "look": the keyboard reads it when it next does.
    private func sayState(quietly: Bool = false) {
        guard let signal else { return }
        let now = Date()
        var doing: StandbyState.Doing
        switch dictation.phase {
        case .idle: doing = .idle
        case .opening: doing = .opening
        case .listening: doing = .listening
        case .recognising: doing = .recognising
        }
        var press = keyPress
        if doing == .idle, let refusal {
            if now < refusal.until {
                doing = .refused
                press = refusal.press
            } else {
                self.refusal = nil
            }
        }
        // A recording that came by a trip and that no keyboard has taken: said, so that
        // the keyboard that comes up where the press was made can take it.
        var awaits: StandbyState.Awaited?
        if let untaken, untaken.press == keyPress, isRecording {
            let since =
                dictation.phase == .listening
                ? now.addingTimeInterval(listeningSince - ProcessInfo.processInfo.systemUptime)
                : nil
            awaits = StandbyState.Awaited(host: untaken.host, since: since)
        }
        signal.say(
            StandbyState(
                date: now, standing: standby.isUp && engineStatus == .ready, doing: doing,
                press: press,
                // Only for a sentence the model was given, and only while it is on its way.
                mayTake: doing == .recognising ? mayTake : nil,
                awaits: awaits, inFront: saysItIsInFront))
        if !quietly { KeySignal.post(.state) }
    }

    /// Starts the clock that asks `KeyWatch`, twice a second, whether a recording the
    /// keyboard's key began goes on.
    ///
    /// **It belongs to nothing else.** It is made when such a recording is begun, and the
    /// one place it is ended is `askTheWatch`, when no such recording is in hand. The
    /// window going, the app leaving or returning to the screen and the button's own
    /// clock do not touch it. In the trial build that left the microphone open it was
    /// asked from the window's clock, and stopped with the window.
    private func watchTheKey() {
        // One left by a recording that ended within the last half second.
        keyClock?.invalidate()
        let timer = Timer(timeInterval: 0.5, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.askTheWatch() }
        }
        RunLoop.main.add(timer, forMode: .common)
        keyClock = timer
    }

    private func askTheWatch() {
        // A recording the app's own button began is not the keyboard's to be watched for.
        let isTheKeys = isRecording && keyPress != nil
        if isTheKeys, let untaken, untaken.press == keyPress {
            watchUntaken(untaken.press)
            return
        }
        let age = signal?.thereAge()
        switch KeyWatch.verdict(isRecording: isTheKeys, thereAge: age) {
        case .over:
            keyClock?.invalidate()
            keyClock = nil
        case .goOn:
            // So that the keyboard knows the app is still there, window or no window; and
            // a stop whose "look" was lost is obeyed within half a second all the same.
            sayState(quietly: true)
            requestArrived()
        case .endForSilence:
            keyPress = nil
            let silent = age.map { String(format: "%.1f s", $0) } ?? "ever"
            Self.log.notice(
                "no word from the keyboard for \(silent, privacy: .public): the recording is ended and kept"
            )
            tap()
        }
    }

    /// A recording that came by a trip and that no keyboard has taken. In front it
    /// goes on, under the app's own screen and limit. Once the app has left the front,
    /// a keyboard takes it by saying that it is there for this press, and from then on
    /// it is watched like any recording a key began; if none does in time it is ended,
    /// and its sentence stays in the app.
    private func watchUntaken(_ press: UUID) {
        let now = ProcessInfo.processInfo.systemUptime
        let leftAgo = leftFrontAt.map { now - $0 }
        if KeyWatch.takes(signal?.there(), press: press, leftAgo: leftAgo) {
            untaken = nil
            if var trip, trip.press == press {
                trip.taken(at: now)
                self.trip = trip
            }
            let waited = Int((leftAgo ?? 0) * 1000)
            Self.log.notice(
                "a keyboard took the trip's recording, \(waited) ms after the app left the front")
            sayState()
            requestArrived()
            return
        }
        switch KeyWatch.verdict(
            isRecording: true, untaken: leftAgo.map { .left($0) } ?? .inFront)
        {
        case .goOn:
            sayState(quietly: true)
            requestArrived()
        case .endForSilence:
            keyPress = nil
            untaken = nil
            Self.log.notice(
                "no keyboard came for the trip's recording within \(Int(KeyWatch.longestUntaken)) s of the app leaving the front: ended and kept"
            )
            tap()
        case .over:
            break
        }
    }

    /// Leaves the sentence for the keyboard whose key asked for it, with nobody pressing
    /// anything. **The one place dictated text is written to disk.**
    ///
    /// Only for a keyboard that is still saying it is on the screen, and marked with the
    /// press it answers, so that no other keyboard and no later press types it. It is
    /// removed again a moment after the keyboard would no longer type it, and the system
    /// is asked for the time to do that, because an app whose window has gone is stopped
    /// within seconds and the sentence would lie there. It is on the app's list either
    /// way.
    ///
    /// - Parameter sentence: what this recording put on the list, or nil when it put
    ///   nothing there. Without that the newest sentence is an earlier one, which is not
    ///   to be typed again.
    private func leaveForKeyboard(_ sentence: Sentence?) {
        guard let press = keyPress else { return }
        keyPress = nil
        guard let sentence, let sharedFolder else { return }
        guard KeyWatch.isThere(signal?.thereAge()) else {
            Self.log.notice("the keyboard that asked has gone: the sentence is kept in the app")
            return
        }
        do {
            let store = HandoffStore(directory: sharedFolder)
            guard let handoff = try store.leave(sentence.text, answering: press) else { return }
            Self.log.notice(
                "a sentence was left for the keyboard that asked, \(sentence.text.count) characters"
            )
            removeUnlessTaken(handoff.id, answering: press)
        } catch {
            Self.log.error(
                "the sentence was not left for the keyboard: \(Self.kind(of: error), privacy: .public)"
            )
        }
    }

    private func removeUnlessTaken(_ id: UUID, answering press: UUID) {
        endHandoverTime()
        left = (id, press)
        handoverTime = UIApplication.shared.beginBackgroundTask(withName: "handing over") {
            [weak self] in
            // Out of time: it goes now, sooner than was meant.
            MainActor.assumeIsolated { self?.removeLeftSentence() }
        }
        Task {
            try? await Task.sleep(for: .seconds(KeyDictation.longestSentence + 1))
            // One left after it is not this wait's to remove.
            guard self.left?.id == id else { return }
            self.removeLeftSentence()
        }
    }

    /// Removes whatever the app left in the shared folder, taken or not: the app is the
    /// only one that leaves anything there. Asked without reading the file, which a
    /// locked phone would refuse.
    private func removeLeftSentence() {
        if let sharedFolder {
            let store = HandoffStore(directory: sharedFolder)
            let wasThere = FileManager.default.fileExists(atPath: store.file.path)
            let isGone = store.clear()
            if wasThere, left != nil {
                Self.log.notice(
                    "the sentence left for the keyboard was not taken; removed: \(isGone ? "yes" : "no", privacy: .public)"
                )
            }
        }
        left = nil
        endHandoverTime()
    }

    private func endHandoverTime() {
        guard handoverTime != .invalid else { return }
        UIApplication.shared.endBackgroundTask(handoverTime)
        handoverTime = .invalid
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
        // The second attempt is made when the app is on the screen again, long after
        // the keyboard that asked: its sentence stays here.
        if isSecondAttempt { keyPress = nil }
        lookAtOwnFiles()
        // Who writes it. Whatever the model does not write, the built-in recogniser
        // writes below, from the same sound; the two are never both taken.
        let plan = runner.plan(seconds: recorded)
        var why: SentencePlan.Why?
        switch plan {
        case .builtIn(let reason):
            why = reason
            if reason.isSaid {
                Self.log.notice(
                    "the built-in recogniser writes this sentence: \(reason.rawValue, privacy: .public)"
                )
            }
        case .model:
            // Before it is asked: the keyboard that waits for this sentence is told how
            // long it may take, the model's time and the built-in recogniser's after it.
            mayTake = ModelUse.longestWait(for: plan)
            sayState()
            let began = ProcessInfo.processInfo.systemUptime
            switch await runner.write(samples, seconds: recorded) {
            case .wrote(let text):
                let took = ProcessInfo.processInfo.systemUptime - began
                let sentence = show(recognised: text, recorded: recorded, took: took, by: .model)
                leaveForKeyboard(sentence)
                sentenceEnded()
                return
            case .silence:
                nothingHeard(in: samples)
                sentenceEnded()
                return
            case .builtIn(let reason):
                why = reason
            }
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
            let sentence = show(
                recognised: transcript.text, recorded: recorded, took: transcript.duration,
                by: .builtIn, why: why.flatMap { $0.isSaid ? $0 : nil })
            leaveForKeyboard(sentence)
        } catch TranscriptionError.emptyResult {
            nothingHeard(in: samples)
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
                keyPress = nil
                standby.sentenceSetAside()
                sayState()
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

    private func nothingHeard(in samples: [Float]) {
        let peak = samples.reduce(Float(0)) { max($0, abs($1)) }
        let loudest = String(format: "%.4f", peak)
        Self.log.notice("nothing was heard, peak \(loudest, privacy: .public)")
        if remark == nil { remark = "沒有聽到內容。" }
    }

    /// The sentence is done with, whatever became of it, and the button answers again.
    private func sentenceEnded() {
        mayTake = nil
        absence.sentenceEnded()
        change {
            $0.recognitionEnded()
            return []
        }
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
    ///
    /// - Returns: the sentence, or nil when there was nothing in it to show.
    @discardableResult
    private func show(
        recognised: String, recorded: TimeInterval, took: TimeInterval,
        by writer: Recogniser = .builtIn, why: SentencePlan.Why? = nil
    ) -> Sentence? {
        var text = recognised
        var heard: String?
        if let pipeline {
            do {
                text = try pipeline.run(recognised).rendered
                heard = pipeline.heard(recognised, asWritten: text)
            } catch {
                // What was said is shown as it was heard, and not lost to a rule.
                Self.log.error("the pipeline failed: \(Self.kind(of: error), privacy: .public)")
            }
        }
        guard !text.allSatisfy(\.isWhitespace) else {
            if remark == nil { remark = "沒有聽到內容。" }
            return nil
        }
        let sentence = Sentence(
            id: nextID, text: text, recognised: recognised, heard: heard, recorded: recorded,
            took: took, writer: writer,
            builtInBecause: why.map {
                RecogniserWords.reason(
                    $0, files: modelFiles, wouldNotLoad: runner.use.trouble == .wouldNotLoad)
            })
        sentences.insert(sentence, at: 0)
        nextID += 1
        if sentences.count > Self.capacity { sentences.removeLast() }
        return sentence
    }

    // MARK: - The recogniser a person chose

    /// Once, at launch: the runner is told what was chosen, and hears of a phone short of
    /// memory. Where the app is, it is told as that changes.
    private func beginWithTheModel() {
        NotificationCenter.default.addObserver(
            forName: UIApplication.didReceiveMemoryWarningNotification, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self, self.recogniser == .model else { return }
                Self.log.notice("the phone says it is short of memory")
                self.runner.memoryWarning()
            }
        }
        lookForTheModel()
        if UIApplication.shared.applicationState == .active { runner.cameToFront() }
    }

    /// Looks how the model's files stand, and tells the runner that and what was chosen.
    /// At launch, when the app is on the screen again, when the sheet is opened and
    /// when the choice changes.
    ///
    /// A look is five questions about sizes and dates. Files that are all there and
    /// were not read since they were written are read, on another thread, which takes
    /// seconds; until that has found them right the model is not on the phone as far as
    /// the runner is told, and cannot be chosen.
    ///
    /// - Parameter sheetOpened: the sheet where the model can be chosen was opened. Until
    ///   it has been, or the model is chosen, nothing is looked for and no folder made.
    func lookForTheModel(sheetOpened: Bool = false) {
        if sheetOpened { looksForTheModel = true }
        guard recogniser == .model || looksForTheModel else { return }
        guard !isDeletingTheModel, let files = PhoneModel.files else { return }
        makeRoom(for: files)
        // While they are being read, what the reading finds is waited for.
        if reading == nil {
            switch files.glance() {
            case .nothing: stand(.nothing)
            case .faulty(let fault): stand(ModelFilesStanding(fault), about: fault.file)
            case .whole: stand(.whole)
            case .unread: read(files)
            }
        }
        tellTheRunner()
    }

    private func tellTheRunner() {
        let holds = PhoneModel.files?.holdsAnything ?? false
        if holds != modelCanBeDeleted { modelCanBeDeleted = holds }
        runner.settings(isChosen: recogniser == .model, isOnThePhone: modelIsOnThePhone)
    }

    /// The model's folder, made once somebody has opened the sheet or chosen the model:
    /// a copy over the cable is made onto a folder that is there, and one that already
    /// carries the mark that keeps a gigabyte out of a backup.
    private func makeRoom(for files: ModelFiles) {
        guard !hasMadeRoom else { return }
        hasMadeRoom = true
        guard !FileManager.default.fileExists(atPath: files.folder.path) else { return }
        do {
            try files.makeFolder()
        } catch {
            Self.log.error(
                "the model's folder could not be made: \(Self.kind(of: error), privacy: .public)")
            return
        }
        let word = PhoneModel.store.markNotForBackup() == true ? "yes" : "no"
        Self.log.notice(
            "the model's folder was made; the models folder is marked as not for backup: \(word, privacy: .public)"
        )
    }

    private func stand(_ standing: ModelFilesStanding, about file: String? = nil) {
        guard standing != modelFiles else { return }
        modelFiles = standing
        // A model's file names are its publisher's, the same on every phone.
        let which = file.map { " (\($0))" } ?? ""
        Self.log.notice(
            "the model's files: \(String(describing: standing), privacy: .public)\(which, privacy: .public)"
        )
    }

    /// Reads the files and holds them to their fingerprints, off the main thread. If the
    /// app is ended in the middle nothing was written down, and it begins again.
    private func read(_ files: ModelFiles) {
        stand(.checking)
        let began = ProcessInfo.processInfo.systemUptime
        let longer = Demo.checkSeconds
        reading = Task.detached(priority: .utility) { [weak self] in
            if longer > 0 { try? await Task.sleep(for: .seconds(longer)) }
            let verdict = files.check()
            let took = ProcessInfo.processInfo.systemUptime - began
            await self?.wasRead(verdict, in: took)
        }
    }

    private func wasRead(_ verdict: ModelFiles.Verdict?, in seconds: TimeInterval) {
        reading = nil
        // Cut off, which only deleting does: what is there is looked at when it is done.
        guard !isDeletingTheModel, let verdict else { return }
        let took = String(format: "%.2f", seconds)
        Self.log.notice("the model's files were read in \(took, privacy: .public) s")
        switch verdict {
        case .whole: stand(.whole)
        case .nothing: stand(.nothing)
        case .faulty(let fault): stand(ModelFilesStanding(fault), about: fault.file)
        case .changedMeanwhile:
            // A copy that is still arriving. Nothing is known yet: looked at again
            // shortly, and read again when it has stopped changing.
            Self.log.notice("the model's files changed while they were read; looking again")
            Task { [weak self] in
                try? await Task.sleep(for: .seconds(3))
                self?.lookForTheModel()
            }
        }
        tellTheRunner()
    }

    /// A person chose a recogniser. The model cannot be chosen until its files have
    /// been read and found right.
    func choose(_ choice: Recogniser) {
        // The one already chosen, chosen again, is still a person choosing: it ends
        // what the app said about taking the choice back.
        guard choice != recogniser || modelWasTakenBack else { return }
        if choice == .model {
            lookForTheModel(sheetOpened: true)
            guard modelIsOnThePhone else { return }
        }
        settings.recogniser = choice
        recogniser = settings.recogniser
        modelWasTakenBack = settings.wasTakenBack
        Self.log.notice("the recogniser chosen is \(self.recogniser.rawValue, privacy: .public)")
        lookForTheModel()
    }

    /// How much room deleting the model would give back, in bytes.
    var bytesDeletingGivesBack: Int64 { PhoneModel.files?.bytesHeld ?? 0 }

    /// A person said to delete the model's files, and said yes when asked.
    ///
    /// Everything in the model's folder goes, and what was written down about it; the
    /// folder stays for the next copy. If the model was chosen, the built-in recogniser
    /// is chosen in its place: there is nothing left to choose. The model is let go
    /// first and a reading of the files is stopped. **A model that hangs is not waited
    /// for**: it is what somebody deletes it for. What it has open it can go on reading
    /// after the name is gone, and the room comes back when it is done with it.
    func deleteTheModel() {
        guard !isDeletingTheModel, let files = PhoneModel.files else { return }
        isDeletingTheModel = true
        deletingFailed = false
        let wasChosen = recogniser == .model
        // A person acting, so whatever the app said about taking the choice back is
        // over too. In this run the built-in one whatever the saved choice then reads.
        settings.recogniser = .builtIn
        recogniser = .builtIn
        modelWasTakenBack = false
        let chosen = wasChosen ? "; it was chosen, and the built-in recogniser is now" : ""
        Self.log.notice("the model's files are being deleted\(chosen, privacy: .public)")
        let reading = reading
        reading?.cancel()
        runner.settings(isChosen: false, isOnThePhone: false)
        Task {
            if await !runner.settled() {
                Self.log.notice("the model did not end what it was doing; deleting all the same")
            }
            await reading?.value
            let failure = await Task.detached(priority: .userInitiated) { () -> String? in
                do {
                    try files.delete()
                    return nil
                } catch {
                    // The kind, as everywhere: a domain and a code, never its words.
                    let error = error as NSError
                    return "\(error.domain) \(error.code)"
                }
            }.value
            if let failure {
                Self.log.error("not all of the model's files went: \(failure, privacy: .public)")
            } else {
                Self.log.notice("the model's files were deleted")
            }
            deletingFailed = failure != nil
            isDeletingTheModel = false
            lookForTheModel(sheetOpened: true)
        }
    }

    /// The mark that a load is under way, kept on the disk for the next launch to find.
    private static func markLoad(_ isLoading: Bool) {
        if isLoading {
            if !PhoneModel.loadMark.set() { log.error("the mark of a load could not be made") }
        } else {
            PhoneModel.loadMark.clear()
        }
    }

    /// A person switched the full stop at the end of a sentence on or off.
    func keepFullStop(_ keeps: Bool) {
        guard keeps != endsWithFullStop else { return }
        settings.endsWithFullStop = keeps
        endsWithFullStop = settings.endsWithFullStop
        let what = endsWithFullStop ? "kept" : "left off"
        Self.log.notice("the full stop at the end is \(what, privacy: .public)")
        // The rule that leaves it off is switched on or off where the pipeline is built.
        loadPipeline()
    }

    /// What the runner did with the model, for the log: kinds and figures, never a word.
    private func record(_ event: ModelRunner.Event) {
        let left = PhoneModel.memoryLeft.map { "\($0) MB left" } ?? "memory not said"
        switch event {
        case .made:
            Self.log.notice("the model's engine was made")
        case .loading(let take):
            Self.log.notice("loading the model, take \(take); \(left, privacy: .public)")
        case .loaded(let take, let seconds):
            let took = String(format: "%.2f", seconds)
            Self.log.notice(
                "the model is loaded, take \(take), in \(took, privacy: .public) s; \(left, privacy: .public)"
            )
        case .wouldNotLoad(let take, let error):
            let there = PhoneModel.files?.glance() == .whole ? "yes" : "no"
            Self.log.error(
                "the model would not load, take \(take): \(Self.kind(of: error), privacy: .public); its files are still as they were read: \(there, privacy: .public)"
            )
        case .letGo:
            Self.log.notice("the model was let go; \(left, privacy: .public)")
        case .asked(let deadline):
            let time = String(format: "%.1f", deadline)
            Self.log.notice(
                "a sentence is the model's, which has \(time, privacy: .public) s; \(left, privacy: .public)"
            )
        case .answered(let seconds, let silence):
            let took = String(format: "%.2f", seconds)
            let what = silence ? "heard nothing" : "wrote a sentence"
            Self.log.notice(
                "the model \(what, privacy: .public) in \(took, privacy: .public) s; \(left, privacy: .public)"
            )
        case .handedOver(let why):
            Self.log.notice(
                "the sentence is handed over to the built-in recogniser: \(why.rawValue, privacy: .public)"
            )
        case .refused(let error):
            let kind = Self.kind(of: error)
            Self.log.error("the model refused a sentence: \(kind, privacy: .public)")
        case .stopped(let seconds):
            let took = String(format: "%.2f", seconds)
            Self.log.notice("the model stopped \(took, privacy: .public) s after it was asked")
        case .givenUp:
            Self.log.error("the model did not stop when called off: not asked again in this run")
        case .lookedAgain:
            Self.log.notice("memory was short with the app in front; asked again")
        }
    }

    // MARK: - What is done with a sentence

    func copy(_ sentence: Sentence) {
        UIPasteboard.general.string = sentence.text
        note = "已複製。"
    }

    /// Copies a sentence as it is written now that a word has been taught.
    func copy(rewritten text: String) {
        UIPasteboard.general.string = text
    }

    func clear() {
        sentences.removeAll()
        note = nil
        lastTaught = nil
        removeLeftSentence()
    }

    // MARK: - Teaching a word

    /// Says what teaching a word would do to a sentence, without teaching it.
    ///
    /// - Returns: nil when there is no dictionary to ask.
    func trial(heard: String, meant: String, on sentence: Sentence) -> TaughtTerms.Trial? {
        pipeline?.trial(heard: heard, meant: meant, on: sentence.recognised)
    }

    /// Keeps a taught word in the person's own dictionary and reads the dictionary
    /// again, so that the next sentence has it.
    ///
    /// - Returns: what went wrong, for the person, or nil.
    func keep(_ lesson: TaughtTerms.Lesson, taughtFrom sentence: Sentence) -> String? {
        do {
            try TaughtTerms.add(lesson, in: UserLocations.dictionaryDirectory)
        } catch {
            return Self.words(forFailureToWrite: error, doing: "kept")
        }
        // Never the word: what a person teaches is made of what they say.
        Self.log.notice("a word was taught")
        loadPipeline()
        var rewritten: String?
        if let now = try? pipeline?.run(sentence.recognised).rendered, now != sentence.text {
            rewritten = now
        }
        lastTaught = Taught(
            sentence: sentence.id, heard: lesson.heard, meant: lesson.meant, rewritten: rewritten)
        note = nil
        return nil
    }

    /// Takes back one word taught on this phone, and reads the dictionary again.
    ///
    /// - Returns: what went wrong, for the person, or nil.
    func forget(_ lesson: TaughtTerms.Kept) -> String? {
        do {
            let wasThere = try TaughtTerms.remove(lesson, in: UserLocations.dictionaryDirectory)
            Self.log.notice(
                "a taught word was taken back: \(wasThere ? "yes" : "it was not there", privacy: .public)"
            )
        } catch {
            return Self.words(forFailureToWrite: error, doing: "taken back")
        }
        if lastTaught?.heard == lesson.heard, lastTaught?.meant == lesson.meant {
            lastTaught = nil
        }
        loadPipeline()
        return nil
    }

    private static func words(forFailureToWrite error: any Error, doing what: String) -> String {
        if error is TaughtTerms.WriteError {
            log.error(
                "a taught word was not \(what, privacy: .public): the file could not be read")
            return "記下教過的詞的那個檔案讀不進來，所以沒有動它。"
        }
        // Which failure, and not its description, which names the folder it was in.
        let failure = error as NSError
        log.error(
            """
            a taught word was not \(what, privacy: .public): \
            \(failure.domain, privacy: .public) \(failure.code)
            """)
        return "寫不進字典（\(failure.domain) \(failure.code)）。"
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
                self.change { $0.interrupted() }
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
                    self.change { $0.interrupted() }
                }
            }
        }
    }

    // MARK: - Words

    /// For the log: why a request was not acted on.
    private static func words(for reason: KeyAnswer.Reason) -> String {
        switch reason {
        case .tooOld: "too old"
        case .notStandingBy: "not standing by"
        case .engineNotReady: "the recogniser is not ready"
        case .busy: "a sentence is in hand"
        case .noRecording: "no recording is in hand"
        case .ownField: "asked from a field of the app's own"
        }
    }

    /// For the log: what became of a trip's return. Never which app.
    private static func words(for outcome: Trip.Outcome) -> String {
        switch outcome {
        case .wentBack(let way): "went back by \(way.rawValue)"
        case .leftByHand: "the person left before it asked"
        case .stayed(let why): "stayed in front, \(why.rawValue)"
        case .ended: "the recording ended in front"
        }
    }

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
