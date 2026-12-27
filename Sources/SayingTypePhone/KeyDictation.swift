import Foundation

/// What a press of the keyboard's microphone key means, and what the keyboard does with
/// what the app says and with the sentence that comes back.
///
/// A press begins and a press ends, as on the app's own button. The keyboard cannot hear
/// (`docs/measurements.md` section 52): it asks the app, which is standing by behind its
/// small window, and types the sentence the app leaves for it.
///
/// **It types only the sentence that answers its own press**, which the app marks with
/// the press's identifier; only within `longestSentence` of the recording's end, or as
/// long as the app says that sentence may take, `longestWait` at the most; and only
/// while it is on the screen. One that comes later is removed and typed nowhere. One that
/// answers another press, or none, it does not touch. The fourth trial build typed
/// whatever was waiting whenever it looked: 117 characters two minutes after the press
/// they answered; section 56.
///
/// **It never opens the app.** With the app not standing by a press does nothing, and the
/// line under the button says where to switch it on.
///
/// A value with no clock, no folder and no text field, so that every ordering of presses,
/// answers and absences can be tested without a phone. It holds an identifier and dates
/// and never a word.
public struct KeyDictation: Equatable, Sendable {

    public enum Phase: Equatable, Sendable {
        case idle
        /// The app has been asked to listen and has not said that it is. `since` is when
        /// it was asked, or when it last said it is opening the microphone for this press.
        case asking(UUID, since: Date)
        /// The app is listening for this keyboard.
        case listening(UUID)
        /// The recording is over. Its sentence is typed if it comes by `until`.
        case awaiting(UUID, until: Date)
        /// The sentence did not come in time, or the keyboard left the field. If it comes
        /// now it is this keyboard's own to remove, and nobody's to type.
        case gaveUp(UUID)
    }

    public enum Effect: Equatable, Sendable {
        /// Leave this request in the shared folder and say "look".
        case ask(KeyRequest.What, UUID)
        /// Say that this keyboard is on the screen.
        case sayThere
        /// Take the waiting sentence, which answers this press, and type it. If it cannot
        /// be taken, `couldNotType`.
        case type(UUID)
        /// Remove the waiting sentence and type nothing.
        case remove
    }

    /// What the person must be told and the app's window cannot say. Nil when all is
    /// well: the window says standing by, listening and recognising.
    public enum Remark: Equatable, Sendable {
        case notStandingBy
        /// The app was asked and did not say it is listening.
        case noAnswer
        /// The app could not open the microphone.
        case refused
        /// The app stopped saying anything while it was listening.
        case appWentQuiet
        /// The app finished and left no sentence: nothing was heard, most likely.
        case noSentence
        /// No sentence came in time. If one was recognised it is in the app.
        case notInTime
        /// The sentence came too late and was not typed. It is in the app.
        case cameTooLate
        /// The sentence is there and could not be taken, so it was not typed.
        case couldNotType
    }

    /// How long the keyboard waits for the app to say it is listening: as long as a
    /// request to begin is good for.
    public static let longestAnswer: TimeInterval = KeyAnswer.longestStart
    /// How long after a recording ended its sentence is still typed. Recognising one took
    /// under a second on the phone; one that comes later than this comes to a person who
    /// has gone on to something else.
    public static let longestSentence: TimeInterval = 6
    /// The longest it waits whatever the app says. A recogniser that is given time by
    /// the length of the recording, and another after it when the first is late, can
    /// need more than `longestSentence` for a long dictation; nobody is still looking at
    /// the field half a minute on.
    public static let longestWait: TimeInterval = 30

    public private(set) var phase: Phase = .idle {
        didSet {
            if case .listening = phase { return }
            listeningSince = nil
        }
    }
    /// When this keyboard saw the app say that it is listening for its press, for the
    /// clock under the button. Nil whenever the app is not listening for it.
    public private(set) var listeningSince: Date?
    /// Whether the app said, a moment ago, that its window is up.
    public private(set) var appStandsBy = false
    /// What became of the last press, when it did not end in a sentence typed.
    private var said: Remark?
    /// The app said, a moment ago, that it has no sentence in hand.
    private var appIsIdle = false
    /// When the recording whose sentence is awaited ended, as far as this keyboard knows.
    private var endedAt: Date?

    public init() {}

    /// What the line under the button says, or nil for nothing.
    public var remark: Remark? {
        if let said { return said }
        switch phase {
        case .idle, .gaveUp: return appStandsBy ? nil : .notStandingBy
        case .asking, .listening, .awaiting: return nil
        }
    }

    /// What the round button shows, in the app's own colours.
    ///
    /// **Red only while the app says it is listening for this press.** Asked and not yet
    /// answered it is grey with a spinner, as it is while the sentence is on its way: it
    /// used to be red from the press, before the microphone was open. Grey with a
    /// microphone when a press would begin nothing, the app not standing by.
    public var face: ButtonFace {
        switch phase {
        case .idle, .gaveUp: appStandsBy ? .ready : .notReady
        case .asking, .awaiting: .busy
        case .listening: .listening
        }
    }

    /// Whether the keyboard has to go on saying it is on the screen: the app ends a
    /// recording, and leaves no sentence, for a keyboard that has stopped.
    public var saysItIsThere: Bool {
        switch phase {
        case .asking, .listening, .awaiting: true
        case .idle, .gaveUp: false
        }
    }

    /// Whether there is a sentence this keyboard has to look for: one to type, or one
    /// of its own that came too late and is to be removed. Otherwise it has no reason to
    /// open the file a sentence waits in, and does not.
    public var looksForSentence: Bool {
        switch phase {
        case .awaiting, .gaveUp: true
        case .idle, .asking, .listening: false
        }
    }

    // MARK: - The key

    /// The key was pressed.
    ///
    /// - Parameter press: the identifier a new press is given.
    public mutating func pressed(at now: Date, press: UUID = UUID()) -> [Effect] {
        switch phase {
        case .asking(let id, _), .listening(let id):
            awaitSentence(id, endedAt: now)
            said = nil
            appIsIdle = false
            return [.ask(.stop, id)]
        case .awaiting:
            // The last sentence is still on its way, and the app would refuse another.
            return []
        case .idle, .gaveUp:
            guard appStandsBy else {
                said = .notStandingBy
                return []
            }
            phase = .asking(press, since: now)
            said = nil
            return [.sayThere, .ask(.start, press)]
        }
    }

    // MARK: - What the app says

    /// The app said something of itself, or it is time to look again.
    ///
    /// **Read what the app says before looking for a sentence**, and call this before
    /// `looked`: the app leaves a sentence before it says it is idle, so that, read in
    /// that order, idle with nothing waiting means that none is coming.
    ///
    /// - Parameters:
    ///   - state: what it last said, or nil when nothing of it can be read.
    ///   - age: how long ago it said so.
    public mutating func appSaid(_ state: StandbyState?, age: TimeInterval, at now: Date)
        -> [Effect]
    {
        let fresh = state.flatMap { StandbyState.isFresh(age) ? $0 : nil }
        appStandsBy = fresh?.standing ?? false
        appIsIdle = fresh?.doing == .idle
        if said == .notStandingBy, appStandsBy { said = nil }

        switch phase {
        case .asking(let id, _):
            // Only what it says of this press. Of another, or of its own button, it is
            // not an answer; `tick` says when there has been none for too long.
            guard let fresh, fresh.press == id else { return [] }
            switch fresh.doing {
            case .listening:
                phase = .listening(id)
                listeningSince = now
            case .refused:
                phase = .idle
                said = .refused
            case .recognising:
                // Begun and ended already, by the app.
                awaitSentence(id, endedAt: now)
                allow(fresh)
            case .opening:
                // It has answered, and a microphone can be slow to open: the wait for an
                // answer begins again for as long as it goes on saying so.
                phase = .asking(id, since: now)
            case .idle:
                break
            }
            return []
        case .listening(let id):
            guard let fresh else {
                // It says what it is doing twice a second while it listens for a key.
                phase = .idle
                said = .appWentQuiet
                return [.ask(.cancel, id)]
            }
            if fresh.press == id {
                switch fresh.doing {
                case .listening, .opening:
                    return []
                case .refused:
                    phase = .idle
                    said = .refused
                    return []
                case .recognising, .idle:
                    break
                }
            }
            // Ended by the app: its limit, a telephone call, its own button.
            awaitSentence(id, endedAt: now)
            allow(fresh)
            return []
        case .awaiting:
            if let fresh { allow(fresh) }
            return []
        case .idle, .gaveUp:
            return []
        }
    }

    /// The recording for this press is over, and its sentence is waited for.
    private mutating func awaitSentence(_ id: UUID, endedAt: Date) {
        self.endedAt = endedAt
        phase = .awaiting(id, until: endedAt.addingTimeInterval(Self.longestSentence))
    }

    /// The app says how long the sentence it is recognising may take. Believed of this
    /// keyboard's own press only, and only to wait longer: it never shortens the wait,
    /// and never brings back one that was given up.
    private mutating func allow(_ state: StandbyState) {
        guard case .awaiting(let id, let until) = phase, state.press == id,
            state.doing == .recognising, let mayTake = state.mayTake, mayTake.isFinite,
            let endedAt
        else { return }
        let allowed = endedAt.addingTimeInterval(min(mayTake, Self.longestWait))
        if allowed > until { phase = .awaiting(id, until: allowed) }
    }

    // MARK: - The sentence

    /// The keyboard looked in the shared folder, after `appSaid`.
    ///
    /// - Parameter answers: the press the waiting sentence says it answers, or nil when
    ///   nothing is waiting or what waits answers no press.
    public mutating func looked(answers: UUID?, isOnScreen: Bool, at now: Date) -> [Effect] {
        switch phase {
        case .awaiting(let id, let until):
            if answers == id {
                guard now <= until else {
                    phase = .idle
                    said = .cameTooLate
                    return [.remove]
                }
                // A keyboard that is not on the screen types into nothing anybody sees.
                guard isOnScreen else { return [] }
                phase = .idle
                said = nil
                return [.type(id)]
            }
            if appIsIdle {
                phase = .idle
                said = .noSentence
            } else if now > until {
                phase = .gaveUp(id)
                said = .notInTime
            }
            return []
        case .gaveUp(let id):
            guard answers == id else { return [] }
            phase = .idle
            // Said only to a keyboard that is still waiting to be told: one that left the
            // field has nobody in front of it who asked.
            if said == .notInTime { said = .cameTooLate }
            return [.remove]
        case .idle, .asking, .listening:
            return []
        }
    }

    /// The sentence could not be typed after all.
    ///
    /// - Parameter isStuck: it is there and could not be removed, so typing it now would
    ///   type it again at every look. Otherwise it was gone when it was reached for.
    public mutating func couldNotType(isStuck: Bool) {
        said = isStuck ? .couldNotType : .noSentence
    }

    // MARK: - The clock, and leaving

    /// Half a second has gone by.
    public mutating func tick(isOnScreen: Bool, at now: Date) -> [Effect] {
        guard isOnScreen else { return leftTheField() }
        if case .asking(let id, let since) = phase,
            now.timeIntervalSince(since) > Self.longestAnswer
        {
            phase = .idle
            said = .noAnswer
            // In place of the start, so that an app that wakes late finds nothing to begin.
            return [.ask(.cancel, id)]
        }
        return saysItIsThere ? [.sayThere] : []
    }

    /// The field is no longer in front of anybody: the keyboard went, or the app it is
    /// in left the front. A recording in hand is cancelled and its sentence stays in the
    /// app; a sentence on its way is no longer this keyboard's to type, and the app is
    /// told so, so that it leaves none in the folder.
    public mutating func leftTheField() -> [Effect] {
        said = nil
        switch phase {
        case .asking(let id, _), .listening(let id), .awaiting(let id, _):
            phase = .gaveUp(id)
            return [.ask(.cancel, id)]
        case .idle, .gaveUp:
            return []
        }
    }
}
