import Foundation
import Observation
import SayingTypePhone
import os

/// What the keyboard shows and what its keys do.
///
/// The keyboard is a program of its own with very little memory, so it holds nothing of
/// the text pipeline: no dictionary, no rules, no engine. And it may not listen: the
/// system refuses a keyboard the microphone (`docs/measurements.md` section 52). So its
/// round button asks the app, which is standing by behind its small window, to listen,
/// and types the sentence the app leaves in answer. What a press means and which
/// sentence is typed is `KeyDictation`'s to say; this carries it out. Besides that it has
/// the few keys without which a keyboard is a trap, the next keyboard, a space, a delete
/// and a return, and the three marks a sentence is most often missing.
///
/// **It reads nothing of what is typed around it.** It asks the text field for no context
/// before or after the cursor, and it sends nothing anywhere: there is no network code in
/// it, with Full Access or without.
///
/// **It opens one app, its own, and only at a press of the round button with the app
/// not standing by**: a trip (`Trip`). The request is left in the shared folder first;
/// the app, in front, listens at once and goes back by itself. For that, and for that
/// alone, the keyboard says one thing of where it is: the process number of the app it
/// is in, a number and never a name, which the controller reads. Without Full Access no
/// trip is made, and a line says what to switch on.
///
/// **A delete held down goes on deleting, and has to stop.** When the next character
/// goes is `HeldDelete`'s to say, which also ends it by itself. Here it ends when the
/// finger lifts or the touch is cancelled, when the keyboard goes and when the app it is
/// in leaves the front, and nothing goes while the keyboard is in no window. One
/// character at a time: a word would mean reading the text.
///
/// **While the app listens for it, the ring round the button follows the voice.** The
/// app says how loud the voice is, a number and never sound, in eight bytes the two
/// programs both have in their memory (`LoudnessLine`); this reads them at every frame
/// of the screen and `VoiceRing` says how far out the ring stands. **Only then**: with
/// no recording of its own in hand it has nothing mapped, runs no clock for the screen
/// and reads nothing.
///
/// **It keeps no record.** Nothing is written when it comes up. What it writes, in the
/// folder it shares with the app, is a request with no word in it and the time it was
/// last on the screen, and only while a sentence is in hand. Its log lines are counts and
/// codes.
@MainActor
@Observable
final class KeyboardModel {

    private static let log = Logger(subsystem: "dev.sayingtype.SayingType", category: "keyboard")

    /// Whether the person has allowed Full Access, as the system reports it.
    var hasFullAccess = false
    /// Whether the system wants this keyboard to draw the key that changes keyboard.
    var needsGlobe = true
    private(set) var dictation = KeyDictation() {
        didSet { followVoiceOrNot() }
    }
    /// A request that could not be written, said until the next press.
    private(set) var failure: String?
    /// How far out the ring round the button stands, 0 at rest to 1: the person's own
    /// voice, as the app hears it. Changed only when it changes, so that a ring at rest
    /// has nothing drawn again.
    private(set) var reach: Double = 0

    /// Set by the controller, which is the one that can reach the text field.
    @ObservationIgnored var insert: (String) -> Void = { _ in }
    @ObservationIgnored var deleteBackward: () -> Void = {}
    @ObservationIgnored var nextKeyboard: () -> Void = {}
    /// Whether the keyboard is in a window.
    @ObservationIgnored var isOnScreen: () -> Bool = { true }
    /// A light tap in the hand when the button turns red, and the word a moment before
    /// that one may be coming, so that it is not late.
    @ObservationIgnored var tap: () -> Void = {}
    @ObservationIgnored var readyTap: () -> Void = {}
    /// Whether `frame` is to be called at every frame of the screen. The controller has
    /// the screen's clock.
    @ObservationIgnored var wantsFrames: (Bool) -> Void = { _ in }
    /// Opens the app this keyboard belongs to, and says whether the call was taken.
    @ObservationIgnored var openApp: (@escaping @MainActor @Sendable (Bool) -> Void) -> Void = {
        $0(false)
    }
    /// The process number of the app the keyboard is in, or nil when its controller
    /// does not say.
    @ObservationIgnored var hostNumber: () -> Int32? = { nil }

    @ObservationIgnored private var folder = SharedContainer.directory()
    @ObservationIgnored private var clock: Timer?
    @ObservationIgnored private var isWatching = false
    @ObservationIgnored private var held = HeldDelete()
    @ObservationIgnored private var deleteClock: Timer?
    @ObservationIgnored private var ring = VoiceRing()
    /// Where the app says how loud the voice is. Mapped only while it listens for this
    /// keyboard.
    @ObservationIgnored private var loudness: LoudnessLine?
    @ObservationIgnored private var isFollowingVoice = false
    @ObservationIgnored private var lookedForLoudnessAt: TimeInterval = 0
    #if DEBUG && targetEnvironment(simulator)
        /// A state asked for from outside, to be photographed. See `KeyboardDemo`.
        private var demo: KeyboardDemo?
        /// The app's part in a film of the ring. See `KeyboardDemo.Voice`.
        @ObservationIgnored private var demoVoice: KeyboardDemo.Voice?
    #endif

    private var signal: KeySignal? { folder.map { KeySignal(directory: $0) } }
    private var store: HandoffStore? { folder.map { HandoffStore(directory: $0) } }

    /// What stands under the button: one place for two things.
    enum Under: Equatable {
        case nothing
        /// How long the app has been listening, counted from when this keyboard saw it
        /// say so.
        case clock(since: Date)
        /// What a person must be told and the app's window cannot say.
        case words(String)
    }

    var under: Under {
        if let since = dictation.listeningSince { return .clock(since: since) }
        if let failure { return .words(failure) }
        guard let remark = dictation.remark else { return .nothing }
        return .words(KeyWords.line(for: remark, canReadApp: canReadApp))
    }

    /// The clock's words at a moment, in the app's own form. The app ends a recording
    /// at its limit by itself, and the keyboard's clock is behind the app's by however
    /// long the word that it is listening took to arrive.
    func clock(at moment: Date, since: Date) -> String {
        var moment = moment
        #if DEBUG && targetEnvironment(simulator)
            // Still for a photograph, running for a film.
            if let demo, demo.levels.isEmpty { moment = demo.now }
        #endif
        // To the thousandth: a moment exactly twelve seconds on must not read as 0:11.
        let elapsed = (moment.timeIntervalSince(since) * 1000).rounded() / 1000
        return PhoneDictation.clock(elapsed, of: PhoneDictation.usualLimit)
    }

    /// Whether what the app says of itself can be read at all. Without Full Access it
    /// cannot, and neither whether the app stands by.
    private var canReadApp: Bool {
        #if DEBUG && targetEnvironment(simulator)
            if let demo { return demo.canReadApp }
            // A simulator says Full Access is off and shares the folder all the same.
            if KeyboardDemo.pretendsFullAccess { return folder != nil }
        #endif
        return hasFullAccess && folder != nil
    }

    // MARK: - Coming and going

    /// The keyboard came up.
    func appeared() {
        #if DEBUG && targetEnvironment(simulator)
            if let asked = KeyboardDemo.asked() {
                // Shown as asked and left alone: nothing is watched and no clock runs,
                // but the screen's for a ring that has a voice to follow.
                demo = asked
                demoVoice?.stop()
                demoVoice = asked.levels.isEmpty ? nil : KeyboardDemo.Voice(levels: asked.levels)
                dictation = asked.dictation
                failure = asked.failure
                if asked.showsGlobe { needsGlobe = true }
                return
            }
        #endif
        folder = SharedContainer.directory()
        // No trip without Full Access: the app could not be opened, nor told what for.
        dictation.field(allowsTrip: canReadApp)
        if !isWatching {
            isWatching = true
            KeySignal.watch(.state) { [weak self] in
                MainActor.assumeIsolated { self?.look() }
            }
        }
        // A sentence both programs lost track of goes here, unread, if it is old.
        _ = store?.waiting()
        look()
        clock?.invalidate()
        let timer = Timer(timeInterval: 0.5, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.tick() }
        }
        RunLoop.main.add(timer, forMode: .common)
        clock = timer
    }

    /// The keyboard is in its window: what the app says is read at once, so that a
    /// recording that came by a trip is taken without waiting for the clock.
    func cameOnScreen() {
        #if DEBUG && targetEnvironment(simulator)
            if demo != nil { return }
        #endif
        look()
    }

    /// The keyboard went away.
    func disappeared() {
        clock?.invalidate()
        clock = nil
        leftTheField()
        #if DEBUG && targetEnvironment(simulator)
            demoVoice?.stop()
            demoVoice = nil
        #endif
    }

    /// The field is no longer in front of anybody: the keyboard went, or the app it is
    /// in left the front.
    func leftTheField() {
        deleteUp()
        failure = nil
        apply(dictation.leftTheField())
    }

    // MARK: - The button

    func pressMicrophone() {
        failure = nil
        // Judged on what the app says now, not half a second ago.
        hearApp(at: Date())
        apply(dictation.pressed(at: Date()))
        if case .asking = dictation.phase { readyTap() }
    }

    private func tick() {
        apply(dictation.tick(isOnScreen: isOnScreen(), at: Date()))
        look()
    }

    /// Reads what the app says of itself and then, if a sentence of this keyboard's may
    /// be there, looks for it. **In that order**: the app leaves a sentence before it
    /// says it is idle, so that idle with nothing waiting means that none is coming.
    private func look() {
        let now = Date()
        hearApp(at: now)
        guard dictation.looksForSentence else { return }
        let answers = store?.waiting(at: now)?.answers
        apply(dictation.looked(answers: answers, isOnScreen: isOnScreen(), at: now))
    }

    private func hearApp(at now: Date) {
        let wasListening = dictation.listeningSince != nil
        let said = signal?.state(at: now)
        apply(dictation.appSaid(said?.state, age: said?.age ?? 0, at: now))
        // And whether a recording that came by a trip waits for a keyboard here.
        let found = dictation.lookedForTrip(isOnScreen: isOnScreen(), host: hostNumber(), at: now)
        if found == [.sayThere] {
            Self.log.notice("a recording that came by a trip was taken by this keyboard")
        } else if !found.isEmpty {
            Self.log.notice(
                "the app did not come within 2 s of being opened: the trip is taken back")
        }
        apply(found)
        // The button has just turned red: the microphone is open, and the hand is told.
        if !wasListening, dictation.listeningSince != nil { tap() }
    }

    private func apply(_ effects: [KeyDictation.Effect]) {
        for effect in effects {
            switch effect {
            case .ask(let what, let press):
                // A trip whose request could not be left opens no app.
                if !ask(what, press), what == .trip {
                    _ = dictation.openingFailed()
                    return
                }
            case .sayThere:
                signal?.sayThere(for: dictation.press)
            case .openApp:
                Self.log.notice("the key asked for a trip: opening the app")
                openApp { [weak self] opened in
                    guard let self, !opened else { return }
                    Self.log.error("the app could not be opened")
                    self.apply(self.dictation.openingFailed())
                }
            case .type(let press):
                type(answering: press)
            case .remove:
                let isGone = store?.clear() ?? false
                Self.log.notice(
                    "a sentence that came too late was not typed; removed: \(isGone ? "yes" : "no", privacy: .public)"
                )
            }
        }
    }

    /// - Returns: whether the request was left.
    @discardableResult
    private func ask(_ what: KeyRequest.What, _ press: UUID) -> Bool {
        let begins = what == .start || what == .trip
        guard let signal else {
            if begins {
                Self.log.error(
                    "a request to \(what.rawValue, privacy: .public) had no shared folder to be left in"
                )
                failure = KeyWords.didNotBegin
            }
            return false
        }
        do {
            // Where the keyboard is, for a trip and for nothing else: a number.
            try signal.ask(what, id: press, host: what == .trip ? hostNumber() : nil)
            KeySignal.post(.request)
            return true
        } catch {
            let code = (error as NSError).code
            Self.log.error(
                "a request to \(what.rawValue, privacy: .public) could not be written: \(code, privacy: .public)"
            )
            if begins { failure = KeyWords.didNotBegin }
            return false
        }
    }

    /// Types the sentence that answers this press, once. Looked at again before it is
    /// taken, so that taking never removes a sentence that is not this press's.
    private func type(answering press: UUID) {
        guard let store, store.waiting()?.answers == press else {
            dictation.couldNotType(isStuck: false)
            return
        }
        switch store.take() {
        case .sentence(let handoff) where handoff.answers == press:
            insert(handoff.text)
            Self.log.notice(
                "the sentence that answered the key was typed, \(handoff.text.count) characters")
        case .sentence, .nothing:
            dictation.couldNotType(isStuck: false)
        case .stuck:
            // Typed now, it would be typed again at every look.
            dictation.couldNotType(isStuck: true)
            Self.log.error("the waiting sentence could not be removed, and was not typed")
        }
    }

    // MARK: - The ring

    /// The ring follows the voice for as long as the app says it is listening for this
    /// keyboard's press, and not a frame longer: that is when the button is red.
    private func followVoiceOrNot() {
        let listens = dictation.listeningSince != nil
        guard listens != isFollowingVoice else { return }
        isFollowingVoice = listens
        ring = VoiceRing()
        if reach != 0 { reach = 0 }
        if listens {
            lookedForLoudnessAt = ProcessInfo.processInfo.systemUptime
            loudness = mapLoudness()
        } else {
            loudness = nil
        }
        wantsFrames(listens)
    }

    /// One frame of the screen, while the ring follows the voice: eight bytes of this
    /// program's own memory are read, and the ring is moved if they say so.
    func frame() {
        guard isFollowingVoice else { return }
        let now = ProcessInfo.processInfo.systemUptime
        // The app makes it before it says that it is listening. If it is not there all
        // the same, it is looked for again twice a second, and the ring is at rest.
        if loudness == nil, now - lookedForLoudnessAt >= 0.5 {
            lookedForLoudnessAt = now
            loudness = mapLoudness()
        }
        ring.follow(loudness?.heard(), at: now)
        if ring.reach != reach { reach = ring.reach }
    }

    private func mapLoudness() -> LoudnessLine? {
        #if DEBUG && targetEnvironment(simulator)
            if demo != nil { return demoVoice.flatMap { LoudnessLine.listener(in: $0.folder) } }
        #endif
        return folder.flatMap { LoudnessLine.listener(in: $0) }
    }

    // MARK: - The delete key

    /// The delete key went down: one character goes, and more while it stays down.
    func deleteDown() {
        held.pressed(at: Date())
        deleteBackward()
        awaitNextDelete()
    }

    /// The finger lifted, or the touch was cancelled. Safe to say twice.
    func deleteUp() {
        held.released()
        deleteClock?.invalidate()
        deleteClock = nil
    }

    private func awaitNextDelete() {
        deleteClock?.invalidate()
        deleteClock = nil
        guard let next = held.next else {
            if held.isHeld {
                held.released()
                Self.log.notice("a held delete stopped by itself at its bound")
            }
            return
        }
        let timer = Timer(fire: next, interval: 0, repeats: false) { [weak self] _ in
            MainActor.assumeIsolated { self?.deleteIsDue() }
        }
        RunLoop.main.add(timer, forMode: .common)
        deleteClock = timer
    }

    private func deleteIsDue() {
        // A keyboard in no window deletes in a field nobody is looking at.
        guard isOnScreen() else {
            deleteUp()
            return
        }
        if held.due(at: Date()) { deleteBackward() }
        awaitNextDelete()
    }
}
