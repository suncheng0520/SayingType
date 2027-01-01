import Foundation
import Observation
import SayingTypeCore
import SayingTypePlatform

/// Everything a person can set, kept between launches.
///
/// One place, because there are now three things that read and change these: the settings
/// window, the menu, and the controller that acts on them. Before this, the mode and the
/// profile lived in the menu and were forgotten at every launch, and each of the others
/// was stored by whichever piece of code happened to own it.
///
/// A change is saved at once and announced through `onChange`, which is how the controller
/// knows to load another model or watch another key. Views observe the properties
/// themselves.
@MainActor @Observable
package final class AppSettings {

    package enum Change: Sendable {
        case mode, profile, model, trigger, microphone, display, rules
        case indicatorTransparency, indicatorPlace, mouse, history
    }

    /// A recognition model as it is offered: the name an engine knows it by, and what to
    /// call it on screen.
    package struct Model: Identifiable, Hashable, Sendable {
        package let name: String
        package let title: String
        package var id: String { name }

        package init(name: String, title: String) {
            self.name = name
            self.title = title
        }
    }

    /// Raw and Correct. Polish is not offered because it is not built, and a setting that
    /// does nothing is worse than no setting.
    package static let modes: [(mode: Mode, title: String)] = [
        (.correct, "校正・套用字典和規則"),
        (.raw, "原樣・只轉成繁體"),
    ]

    package static let profiles: [(name: String, title: String)] = [
        ("writing", "寫作"),
        ("chat", "聊天"),
        ("coding", "程式"),
        ("default", "一般"),
    ]

    @ObservationIgnored package var onChange: ((Change) -> Void)?
    @ObservationIgnored private let defaults: UserDefaults

    package let models: [Model]

    package var mode: Mode {
        didSet {
            guard mode != oldValue else { return }
            defaults.set(mode.rawValue, forKey: Key.mode)
            onChange?(.mode)
        }
    }

    package var profile: String {
        didSet {
            guard profile != oldValue else { return }
            defaults.set(profile, forKey: Key.profile)
            onChange?(.profile)
        }
    }

    package var model: String {
        didSet {
            guard model != oldValue else { return }
            defaults.set(model, forKey: Key.model)
            onChange?(.model)
        }
    }

    package var trigger: Trigger {
        didSet {
            guard trigger != oldValue else { return }
            trigger.store(in: defaults)
            onChange?(.trigger)
        }
    }

    /// Which microphone to record from, as `InputDevice.uid`, or nil for the system's.
    /// Set it with `chooseMicrophone`, which keeps the name beside it.
    package private(set) var microphoneUID: String?

    /// What the chosen microphone was called when it was chosen, so that it can still be
    /// named while it is not connected.
    package private(set) var microphoneName: String?

    /// Whether a word says so when a sentence has gone in. It used to be whether the
    /// result panel was shown after every sentence, and is kept under the same key. A
    /// sentence that did not reach the cursor is said whatever this is.
    package var showsResults: Bool {
        didSet {
            guard showsResults != oldValue else { return }
            defaults.set(showsResults, forKey: Key.showsResults)
            onChange?(.display)
        }
    }

    /// Whether to show the words in the indicator while they are being said.
    ///
    /// Off until a person asks for it. It was on, and the person who dictates with this
    /// said twice that it took them out of what they were saying: a wrong character
    /// going past made them wonder what they had said wrong and want to say the word
    /// again. What is typed is the same either way.
    package var showsLivePreview: Bool {
        didSet {
            guard showsLivePreview != oldValue else { return }
            defaults.set(showsLivePreview, forKey: Key.showsLivePreview)
            onChange?(.display)
        }
    }

    /// How much of what is behind the indicator shows through it, within
    /// `indicatorTransparencies`.
    ///
    /// Some of it by default, at the word of the person who dictates with this: it stands
    /// over the page they are writing on.
    package var indicatorTransparency: Double {
        didSet {
            guard indicatorTransparency != oldValue else { return }
            defaults.set(indicatorTransparency, forKey: Key.indicatorTransparency)
            onChange?(.indicatorTransparency)
        }
    }

    /// From hiding what is behind it to as faint as its words can still be read.
    package static let indicatorTransparencies = 0.0...0.6
    package static let usualTransparency = 0.3

    /// A stored transparency, or the usual one where there is none that can be used: an
    /// indicator that cannot be seen would look like an app that does not work.
    private static func transparency(stored: Double?) -> Double {
        guard let stored, indicatorTransparencies.contains(stored) else {
            return usualTransparency
        }
        return stored
    }

    /// Where the indicator was dragged to, or nil for where it stands by itself.
    package var indicatorPlace: PanelPlace? {
        didSet {
            guard indicatorPlace != oldValue else { return }
            if let indicatorPlace {
                defaults.set(indicatorPlace.stored, forKey: Key.indicatorPlace)
            } else {
                defaults.removeObject(forKey: Key.indicatorPlace)
            }
            onChange?(.indicatorPlace)
        }
    }

    /// Whether holding the left mouse button still begins a recording that goes on with
    /// nothing held, as well as the key.
    ///
    /// Off until a person asks for it, because it means watching every press of the mouse:
    /// which button, and whether the pointer moved while it was down.
    package var startsByMouse: Bool {
        didSet {
            guard startsByMouse != oldValue else { return }
            defaults.set(startsByMouse, forKey: Key.startsByMouse)
            onChange?(.mouse)
        }
    }

    /// How many seconds the left button is held still to begin: one of
    /// `MouseHoldPolicy.offeredSeconds`.
    package var mouseHoldSeconds: Int {
        didSet {
            guard mouseHoldSeconds != oldValue else { return }
            defaults.set(mouseHoldSeconds, forKey: Key.mouseHoldSeconds)
            onChange?(.mouse)
        }
    }

    /// Whether each sentence is kept on this machine's disk, so that the history is there
    /// after a relaunch and what a person says can be counted.
    ///
    /// Off until a person asks: what they dictate is as private as anything they type.
    /// Switching it off stops keeping; what is kept stays until it is deleted.
    package var keepsHistory: Bool {
        didSet {
            guard keepsHistory != oldValue else { return }
            defaults.set(keepsHistory, forKey: Key.keepsHistory)
            onChange?(.history)
        }
    }

    /// Whether a sound says when to start speaking.
    package var playsStartCue: Bool {
        didSet {
            guard playsStartCue != oldValue else { return }
            defaults.set(playsStartCue, forKey: Key.playsStartCue)
            onChange?(.display)
        }
    }

    /// Whether the microphone is opened when the key goes down, before the hold is known
    /// to be one, so that it is listening by the time it is.
    package var opensMicrophoneEarly: Bool {
        didSet {
            guard opensMicrophoneEarly != oldValue else { return }
            defaults.set(opensMicrophoneEarly, forKey: Key.opensMicrophoneEarly)
            onChange?(.display)
        }
    }

    /// How long one recording may be, in minutes: one of `RecordingLimit.offered`. It is
    /// read when a recording begins, so a change is for the next one.
    package var recordingMinutes: Int {
        didSet {
            guard recordingMinutes != oldValue else { return }
            defaults.set(recordingMinutes, forKey: Key.recordingMinutes)
            onChange?(.display)
        }
    }

    /// Whether what is said while thinking is left out of what is typed: 嗯 and 呃, and a
    /// word or a character said again while looking for the next. Off until somebody asks:
    /// it is the one choice here that removes something that was said.
    ///
    /// Named for the first of the four rules it asks for, which was the only one until
    /// 2026-12-28; the key it is saved under is the same, so whoever had it on has it on.
    package var dropsHesitations: Bool {
        didSet {
            guard dropsHesitations != oldValue else { return }
            defaults.set(dropsHesitations, forKey: Key.dropsHesitations)
            onChange?(.rules)
        }
    }

    /// Whether the full stop at the end of what was said is left off. Off until somebody
    /// asks: it is a preference, for a person who says one thought in several holds of
    /// the key and does not want a sentence ended at each.
    package var dropsFinalFullStop: Bool {
        didSet {
            guard dropsFinalFullStop != oldValue else { return }
            defaults.set(dropsFinalFullStop, forKey: Key.dropsFinalFullStop)
            onChange?(.rules)
        }
    }

    /// The same choice said the positive way, which is how the settings window says it:
    /// whether what was said ends in the full stop the engine gave it. On until somebody
    /// switches it off.
    ///
    /// **Nothing of its own is saved.** It is `dropsFinalFullStop` turned round, so the
    /// key, the rule's identifier and whatever a person chose before the window said it
    /// this way all keep their sense. It writes no full stop where an engine wrote none.
    package var endsWithFullStop: Bool {
        get { !dropsFinalFullStop }
        set { dropsFinalFullStop = !newValue }
    }

    /// Whether four or more digits said one by one are written as figures. Off until
    /// somebody asks: it is a preference, for a person who reads out codes, years and
    /// telephone numbers to an engine that writes them as Chinese numerals.
    package var writesDigitsAsFigures: Bool {
        didSet {
            guard writesDigitsAsFigures != oldValue else { return }
            defaults.set(writesDigitsAsFigures, forKey: Key.writesDigitsAsFigures)
            onChange?(.rules)
        }
    }

    /// The shipped rules that are off until asked for, and have been asked for here.
    package var enabledRules: [String] {
        (dropsHesitations ? Rule.fillers : [])
            + (dropsFinalFullStop ? [Rule.finalFullStop] : [])
            + (writesDigitsAsFigures ? [Rule.spokenDigits] : [])
    }

    private enum Key {
        static let mode = "mode"
        static let profile = "profile"
        static let model = "model.name"
        static let microphoneUID = "microphone.uid"
        static let microphoneName = "microphone.name"
        static let showsResults = "results.show"
        static let showsLivePreview = "preview.live"
        static let indicatorTransparency = "indicator.transparency"
        static let indicatorPlace = "indicator.place"
        static let playsStartCue = "cue.start"
        static let opensMicrophoneEarly = "microphone.early"
        static let recordingMinutes = "recording.minutes"
        static let startsByMouse = "mouse.start"
        static let keepsHistory = "history.keep"
        static let mouseHoldSeconds = "mouse.seconds"
        static let dropsHesitations = "rules.hesitations.drop"
        static let dropsFinalFullStop = "rules.fullstop.drop"
        static let writesDigitsAsFigures = "rules.digits.figures"
    }

    /// - Parameters:
    ///   - models: what is offered, in the order to offer it.
    ///   - defaultModel: used until one is chosen, and again if the stored choice is no
    ///     longer offered, so the app is never left loading something nobody can select.
    package init(
        defaults: UserDefaults = .standard, models: [Model], defaultModel: String
    ) {
        self.defaults = defaults
        self.models = models

        let storedMode = defaults.string(forKey: Key.mode).flatMap(Mode.init(rawValue:))
        mode = Self.modes.map(\.mode).first { $0 == storedMode } ?? .correct
        let storedProfile = defaults.string(forKey: Key.profile)
        profile = Self.profiles.map(\.name).first { $0 == storedProfile } ?? "writing"
        let storedModel = defaults.string(forKey: Key.model)
        model = models.map(\.name).first { $0 == storedModel } ?? defaultModel
        trigger = Trigger.stored(in: defaults)
        let uid = defaults.string(forKey: Key.microphoneUID)
        microphoneUID = uid?.isEmpty == false ? uid : nil
        microphoneName = defaults.string(forKey: Key.microphoneName)
        showsResults = defaults.object(forKey: Key.showsResults) as? Bool ?? true
        showsLivePreview = defaults.object(forKey: Key.showsLivePreview) as? Bool ?? false
        indicatorTransparency = Self.transparency(
            stored: defaults.object(forKey: Key.indicatorTransparency) as? Double)
        indicatorPlace = PanelPlace(
            stored: defaults.array(forKey: Key.indicatorPlace) as? [Double])
        playsStartCue = defaults.object(forKey: Key.playsStartCue) as? Bool ?? true
        opensMicrophoneEarly =
            defaults.object(forKey: Key.opensMicrophoneEarly) as? Bool ?? true
        let storedMinutes = defaults.object(forKey: Key.recordingMinutes) as? Int
        recordingMinutes =
            RecordingLimit.offered.first { $0 == storedMinutes } ?? RecordingLimit.usual
        startsByMouse = defaults.object(forKey: Key.startsByMouse) as? Bool ?? false
        keepsHistory = defaults.object(forKey: Key.keepsHistory) as? Bool ?? false
        let storedSeconds = defaults.object(forKey: Key.mouseHoldSeconds) as? Int
        mouseHoldSeconds =
            MouseHoldPolicy.offeredSeconds.first { $0 == storedSeconds }
            ?? MouseHoldPolicy.usualSeconds
        dropsHesitations = defaults.object(forKey: Key.dropsHesitations) as? Bool ?? false
        dropsFinalFullStop =
            defaults.object(forKey: Key.dropsFinalFullStop) as? Bool ?? false
        writesDigitsAsFigures =
            defaults.object(forKey: Key.writesDigitsAsFigures) as? Bool ?? false
    }

    /// Names the microphone to record from, or nil to follow the system's input.
    package func chooseMicrophone(_ device: InputDevice?) {
        guard device?.uid != microphoneUID else { return }
        microphoneUID = device?.uid
        microphoneName = device?.name
        if let device {
            defaults.set(device.uid, forKey: Key.microphoneUID)
            defaults.set(device.name, forKey: Key.microphoneName)
        } else {
            defaults.removeObject(forKey: Key.microphoneUID)
            defaults.removeObject(forKey: Key.microphoneName)
        }
        onChange?(.microphone)
    }

    package var modeTitle: String {
        Self.modes.first { $0.mode == mode }?.title ?? mode.rawValue
    }

    package var profileTitle: String {
        Self.profiles.first { $0.name == profile }?.title ?? profile
    }
}

/// What the controller is doing, for anything on screen that describes it.
@MainActor @Observable
package final class DictationStatus {

    package enum State: Equatable, Sendable {
        case loading
        case ready
        case recording
        case thinking
        case failed(String)
    }

    package var state: State = .loading
    /// One line saying how to dictate with whichever trigger is live right now.
    package var triggerHint = ""
    /// False for an engine that cannot show words while they are said.
    package var canPreview = true
    /// True while right Command is chosen but cannot be watched yet, for want of the
    /// Accessibility permission.
    package var isWaitingForHoldPermission = false
    /// True while the mouse is chosen to begin a recording and cannot be watched yet, for
    /// want of the same permission.
    package var isWaitingForMousePermission = false
    /// False while the chosen model has still to be downloaded.
    package var modelIsInstalled = true
    /// The person's own rule files that were left out, each with why. Dictation goes on
    /// without them, so this is the only place they will learn of it.
    package var personalFileProblems: [String] = []
    /// How much of what was dictated is kept on disk.
    package var keptHistory = HistoryStore.Summary.none
    /// What went wrong reading or writing the kept sentences, if something did.
    package var historyProblem: String?

    package init() {}
}
