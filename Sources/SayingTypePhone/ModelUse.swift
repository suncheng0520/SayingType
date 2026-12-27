import Foundation

/// Who writes a sentence on the phone: the model a person chose, or the built-in
/// recogniser, and why.
public enum SentencePlan: Equatable, Sendable {
    /// The model is asked and has this long, in seconds, to answer. A load that is still
    /// under way is inside the same time.
    case model(deadline: TimeInterval)
    /// The built-in recogniser writes it.
    case builtIn(Why)

    /// Why the built-in recogniser writes a sentence. The first eight are as a rule known
    /// before the model is asked, and the last five found out while it is.
    ///
    /// The name of a case is what the log holds. It is a kind and never an error's
    /// words.
    public enum Why: String, CaseIterable, Equatable, Sendable {
        /// Nobody chose the model. Nothing is said of it.
        case notChosen
        /// Chosen, and its files are not on the phone, or not all of them.
        case notOnThePhone
        /// The app is behind another with no window up, where the phone lets it compute
        /// nothing on the graphics processor.
        case behindNoWindow
        /// It was let go and nothing has asked for it since.
        case notLoaded
        /// Too little memory is left to the app, for a decode or for the model itself.
        case memoryShort
        /// It refused a sentence or would not load, and is left alone until the app is
        /// next on the screen.
        case resting
        /// The decode before this one was called off and has not said that it stopped.
        /// The engine does one thing at a time, and this sentence would wait behind it.
        case stillStopping
        /// It stopped answering, and is not asked again until the app is opened anew.
        case givenUp

        /// It was still being loaded when the time was up, or still is and the sentence
        /// before this one waited for it in vain.
        case notLoadedInTime
        /// Its files are there and would not load.
        case wouldNotLoad
        /// It threw.
        case refused
        /// It had begun and the time was up.
        case late
        /// The app left the screen with no window up, or the window went, while the
        /// sentence was the model's.
        case lostItsPlace

        /// Whether the person is told. Everything but not having chosen it.
        public var isSaid: Bool { self != .notChosen }
    }
}

/// What the phone app does with the model: when it is loaded and let go, who writes each
/// sentence, and what is done when it is slow or refuses.
///
/// The model costs a gigabyte of the 3.4 the phone gives the app, and it computes on the
/// graphics processor, which the phone allows an app only on the screen or behind its
/// small window. So it is held only where it can be used: with the app in front or the
/// window up. And every sentence it is asked for can be written by the built-in
/// recogniser instead, from the same sound, which is still in memory.
///
/// **A sentence has one writer, and is never without one.** From the moment the model
/// is asked, the sentence is the model's until one of two things: it answers, and that
/// is the sentence; or the sentence is handed over, once, and from then on the built-in
/// recogniser writes it and nothing the model says of it is taken. Not chosen, not
/// there, not loaded, slow, refusing or hung, the answer is the same, and the reason is
/// kept as a kind. A test goes through every order of events five deep and holds that
/// no order gives a sentence two writers or none.
///
/// **Slow is not hung, and loading is not slow.** A model still loading when the time is
/// up has done nothing wrong and is asked again once it is there; one sentence waits for
/// a load, and the next is not kept waiting for the same one. A decode that runs over
/// is called off, which it answers within a token; until it has, it is not asked for
/// another sentence, which would only wait behind it. If it never says so, or a second
/// decode running goes over, nothing more is asked of it in this run of the app, and
/// nothing waits for it: its memory stays until the app is opened anew, because the
/// only way to give it back is to wait for the decode.
///
/// **The memory a model gave back is not counted on.** Letting go returns at once and
/// the system's count of the app follows later, by a second and a half on a Mac and
/// nobody knows by how much on a phone. So nothing here supposes it: a load and a
/// decode are each begun only when the phone says, at that moment, that there is room.
///
/// A value with no engine, no screen and no clock in it, so that the orders in which a
/// person leaves, returns, presses and waits can be tested without a phone. `Effect`s
/// are for the app to carry out. **Letting go may be asked while a decode runs**: the
/// engine does one thing at a time, so it happens straight after.
public struct ModelUse: Equatable, Sendable {

    public enum Standing: Equatable, Sendable {
        case usable
        /// Until the app is next on the screen.
        case resting
        /// Until the app is opened anew.
        case givenUp
    }

    public enum Effect: Equatable, Sendable {
        /// Load the model, and say `loaded` or `loadFailed` with this number.
        case load(Int)
        /// Let the model go.
        case letGo
        /// The sentence is the built-in recogniser's from here, for this reason: give it
        /// the same sound, and take nothing the model says of this sentence. Call the
        /// model's attempt off. Then, if `isCallingOff`, give it `longestCallingOff` to
        /// come back, and say how it did: `calledOff`, or `refused` if it threw.
        case handOver(SentencePlan.Why)
    }

    /// The least memory, in megabytes, that must be left to the app before a decode is
    /// begun. A piece of thirty seconds took about 630 at its most on the phone
    /// (`docs/measurements.md` section 63).
    public static let floor = 1500
    /// The least that must be left before the model is loaded: the 1100 it takes, and
    /// the floor for a decode after it.
    public static let loadFloor = 2600
    /// How long a decode that was called off has to say so, in seconds.
    public static let longestCallingOff: TimeInterval = 2
    /// How many decodes running may go over their time before the model is given up.
    public static let latesAllowed = 1
    /// What the built-in recogniser is allowed after the model's time is up, in seconds:
    /// as long as the keyboard waits for it today.
    public static let builtInAllowance: TimeInterval = KeyDictation.longestSentence

    /// How long the model has for a recording of this length: a second and a half, and a
    /// tenth of the recording. On the phone 5.9 s took 0.88 s at the worst, against 2.1,
    /// and 59.5 s took 5.0, against 7.5 (sections 62 and 63).
    public static func deadline(forSeconds seconds: TimeInterval) -> TimeInterval {
        1.5 + max(0, seconds) / 10
    }

    /// How long a keyboard may wait for a sentence with this plan, from the end of its
    /// recording: the model's time, and the built-in recogniser's after it. Nil when the
    /// built-in recogniser has it from the start, and the keyboard waits as it always
    /// has.
    ///
    /// For the longest recording the app makes, two minutes, that is 19.5 s. It is held
    /// to `KeyDictation.longestWait` all the same, which a recording of under 225 s
    /// does not reach.
    public static func longestWait(for plan: SentencePlan) -> TimeInterval? {
        guard case .model(let deadline) = plan else { return nil }
        return min(deadline + builtInAllowance, KeyDictation.longestWait)
    }

    /// The model is the recogniser that was chosen.
    public private(set) var isChosen = false
    /// Its files are on the phone, all of them.
    public private(set) var isOnThePhone = false
    public private(set) var isInFront = false
    /// The small window is up and has not been asked to go. Asked, and not gone: the
    /// phone took seven minutes to say a window had gone that it was asked to end.
    public private(set) var windowStands = false
    /// The app has asked for a load and has not let go since.
    public private(set) var isHeld = false
    /// That load has finished.
    public private(set) var isLoaded = false
    /// The sentence in hand is the model's: it was asked, and has neither answered nor
    /// been handed over.
    public private(set) var isAsked = false
    /// A decode was called off and has not said that it stopped.
    public private(set) var isCallingOff = false
    public private(set) var standing: Standing = .usable
    /// What last went wrong with the model, for the row that shows its state. Nil once
    /// it has written a sentence since.
    public private(set) var trouble: SentencePlan.Why?
    /// Which load is the one in force; an answer about an earlier one is not believed.
    public private(set) var take = 0
    /// The model had been loaded when the sentence in hand was the model's, so it has
    /// begun on it. Kept apart from `isLoaded`, which letting go takes away.
    private var hasBegun = false
    /// A sentence waited for the load in force until its time was up.
    private var loadWasWaitedFor = false
    private var latesRunning = 0

    public init() {}

    /// Whether the phone lets the model compute where the app is now.
    public var hasItsPlace: Bool { isInFront || windowStands }

    // MARK: - Who writes a sentence

    /// Who writes the sentence whose recording has just ended.
    ///
    /// - Parameters:
    ///   - seconds: how long the recording is.
    ///   - memoryLeft: megabytes the phone still allows the app, asked now, or nil when
    ///     it does not say.
    public func plan(seconds: TimeInterval, memoryLeft: Int?) -> SentencePlan {
        guard isChosen else { return .builtIn(.notChosen) }
        guard isOnThePhone else { return .builtIn(.notOnThePhone) }
        switch standing {
        case .givenUp: return .builtIn(.givenUp)
        case .resting: return .builtIn(.resting)
        case .usable: break
        }
        guard hasItsPlace else { return .builtIn(.behindNoWindow) }
        guard isHeld else {
            return .builtIn(trouble == .memoryShort ? .memoryShort : .notLoaded)
        }
        guard !isCallingOff else { return .builtIn(.stillStopping) }
        // Waited for once in vain, a load is a slow one or one that will never end.
        guard isLoaded || !loadWasWaitedFor else { return .builtIn(.notLoadedInTime) }
        if let memoryLeft, memoryLeft < Self.floor { return .builtIn(.memoryShort) }
        return .model(deadline: Self.deadline(forSeconds: seconds))
    }

    // MARK: - What a person chose, and where the app is

    /// What was chosen, or whether the files are there, changed; or the app has just
    /// been opened and says both for the first time. Chosen anew, or its files put there
    /// anew, a model that was resting is tried again: that is what the person is asking.
    public mutating func settings(isChosen: Bool, isOnThePhone: Bool, memoryLeft: Int?)
        -> [Effect]
    {
        let wasWanted = self.isChosen && self.isOnThePhone
        self.isChosen = isChosen
        self.isOnThePhone = isOnThePhone
        guard isChosen else { return letGo(.notChosen) }
        guard isOnThePhone else { return letGo(.notOnThePhone) }
        if !wasWanted, standing == .resting { standing = .usable }
        return loadIfDue(memoryLeft)
    }

    /// The app is on the screen.
    public mutating func cameToFront(memoryLeft: Int?) -> [Effect] {
        isInFront = true
        if standing == .resting { standing = .usable }
        return loadIfDue(memoryLeft)
    }

    /// The app is behind another, or the phone is locked.
    public mutating func leftTheFront() -> [Effect] {
        isInFront = false
        return lostItsPlaceIfSo()
    }

    /// The small window is up.
    public mutating func windowWentUp(memoryLeft: Int?) -> [Effect] {
        windowStands = true
        return loadIfDue(memoryLeft)
    }

    /// The small window was asked to go, or has gone, whichever is heard of first.
    public mutating func windowWentDown() -> [Effect] {
        windowStands = false
        return lostItsPlaceIfSo()
    }

    /// The phone said it is short of memory. A decode under way is left to finish, its
    /// answer is taken, and the model goes straight after it.
    public mutating func memoryWarning() -> [Effect] {
        letGo(.memoryShort)
    }

    // MARK: - A sentence

    /// A recording begins.
    public mutating func recordingBegan(memoryLeft: Int?) -> [Effect] {
        loadIfDue(memoryLeft)
    }

    /// The model was asked for the sentence, as `plan` said. If it is still being
    /// loaded, the sentence waits for that inside its time.
    public mutating func asked() {
        isAsked = true
        hasBegun = isLoaded
    }

    /// The model came back with text or with silence.
    ///
    /// - Returns: whether that is the sentence. False when the sentence was handed over
    ///   first: the built-in recogniser writes it, and this is only the model saying
    ///   that it has stopped.
    public mutating func answered() -> Bool {
        if isCallingOff {
            isCallingOff = false
            return false
        }
        guard isAsked else { return false }
        isAsked = false
        latesRunning = 0
        trouble = nil
        return true
    }

    /// It threw: not silence, and not that it was called off. It is let go, and left
    /// alone until the app is next on the screen.
    public mutating func refused() -> [Effect] {
        var effects: [Effect] = []
        if isAsked {
            isAsked = false
            effects.append(.handOver(.refused))
        }
        isCallingOff = false
        if standing != .givenUp { trouble = .refused }
        return effects + rest()
    }

    /// The sentence's time is up and the model has not answered.
    ///
    /// Still loading: the load goes on and nothing is held against the model. Decoding:
    /// it is called off, and a second one running is the end of it for this run of the
    /// app.
    public mutating func timeUp() -> [Effect] {
        guard isAsked else { return [] }
        isAsked = false
        guard hasBegun else {
            loadWasWaitedFor = true
            trouble = .notLoadedInTime
            return [.handOver(.notLoadedInTime)]
        }
        latesRunning += 1
        trouble = .late
        if latesRunning > Self.latesAllowed {
            giveUp()
        } else {
            isCallingOff = true
        }
        return [.handOver(.late)]
    }

    /// What became of a decode that was called off and neither answered nor threw.
    ///
    /// - Parameter answered: whether it said that it stopped within `longestCallingOff`.
    public mutating func calledOff(answered: Bool) {
        guard isCallingOff else { return }
        isCallingOff = false
        if !answered { giveUp() }
    }

    // MARK: - A load

    /// The load with this number finished.
    public mutating func loaded(_ take: Int) {
        guard take == self.take, isHeld else { return }
        isLoaded = true
        if isAsked { hasBegun = true }
    }

    /// The load with this number failed. The model is left alone until the app is next
    /// on the screen, and a sentence that was waiting for it is the built-in
    /// recogniser's. Said twice of one load, the second changes nothing.
    public mutating func loadFailed(_ take: Int) -> [Effect] {
        guard take == self.take, isHeld else { return [] }
        var effects: [Effect] = []
        if isAsked {
            isAsked = false
            effects.append(.handOver(.wouldNotLoad))
        }
        trouble = .wouldNotLoad
        return effects + rest()
    }

    // MARK: -

    private mutating func loadIfDue(_ memoryLeft: Int?) -> [Effect] {
        guard isChosen, isOnThePhone, standing == .usable, hasItsPlace, !isHeld else {
            return []
        }
        if let memoryLeft, memoryLeft < Self.loadFloor {
            trouble = .memoryShort
            return []
        }
        if trouble == .memoryShort { trouble = nil }
        isHeld = true
        isLoaded = false
        loadWasWaitedFor = false
        take += 1
        return [.load(take)]
    }

    /// Nothing is let go of a model that was given up: the one way is to wait for it.
    ///
    /// - Parameter why: the reason a sentence that was only waiting for the load is
    ///   handed over for. There is nothing left for it to wait for.
    private mutating func letGo(_ why: SentencePlan.Why) -> [Effect] {
        guard isHeld, standing != .givenUp else { return [] }
        isHeld = false
        isLoaded = false
        guard isAsked, !hasBegun else { return [.letGo] }
        isAsked = false
        if why.isSaid { trouble = why }
        return [.handOver(why), .letGo]
    }

    private mutating func rest() -> [Effect] {
        if standing == .usable { standing = .resting }
        return letGo(.resting)
    }

    private mutating func giveUp() {
        standing = .givenUp
        isAsked = false
        isCallingOff = false
        trouble = .givenUp
    }

    private mutating func lostItsPlaceIfSo() -> [Effect] {
        guard !hasItsPlace else { return [] }
        var effects: [Effect] = []
        if isAsked {
            isAsked = false
            trouble = .lostItsPlace
            // A sentence that was only waiting for the load has no decode to call off.
            if hasBegun { isCallingOff = true }
            effects.append(.handOver(.lostItsPlace))
        }
        return effects + letGo(.lostItsPlace)
    }
}
