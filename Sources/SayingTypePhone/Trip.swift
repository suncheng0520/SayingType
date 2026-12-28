import Foundation

/// A press of the keyboard's button with the app not standing by: the app comes to the
/// front, listens at once, puts its small window up, and goes back by itself to the app
/// the person was typing in. After it the app is standing by, so the next sentence needs
/// no trip. The user asked for it on 2026-12-28; `docs/measurements.md` section 71.
///
/// **Going back is not something Apple offers an app.** The app learns which app the
/// keyboard was in from a record the system keeps and does not publish, and opens that
/// app again by a call it does not publish either, or by an address where the app has
/// one that only brings it forward. Either may be gone with the next release. So every
/// step here has one answer when something is missing, refused or slow: **the app stays
/// in front, still recording, and says how to go back by hand.** Nothing a person said
/// is lost to a return that failed.
///
/// **The microphone is asked for first**, before this value exists, so that the head of
/// the sentence is heard. The window is asked for once the microphone listens, and the
/// app goes back only when both are true: behind another app with no window it would be
/// stopped at the end of the sentence, and would not be standing by for the next.
///
/// **It waits `settle` in front before it asks.** Asked while the app is still coming
/// forward, the system is reported to pass the call over without a word.
///
/// **Two ways back, one after the other.** By the other app's identifier first, which
/// brings any app back as it was left. If that call is missing, or the app is still in
/// front `obeyWithin` after it, by the app's address, for the few apps
/// `ReturnAddress` has one for.
///
/// **It waits `readyBy` for the microphone, the window and the name, and no longer.**
/// A trip that has all three goes back as soon as it has them, half a second or so
/// after it began; only a slow one sees the wait. What cannot come is not waited for:
/// a window that is refused and a record that cannot be read end it at once. All of
/// it is over about `longestInFront` after it began: by then the app has gone back,
/// or says that it has not.
///
/// **The window is its own matter.** It is asked for as soon as the microphone
/// listens, whether or not the app can go back, because it is what lets a person who
/// goes back by hand take the recording with them.
///
/// A value with no screen, no microphone and no name in it: which app it is, is held
/// by whatever carries this out, and nowhere else. So every order of answers can be
/// tested without a phone, and what this remembers of a trip, for whoever is trying
/// the build to read back, can name no app.
public struct Trip: Equatable, Sendable {

    /// Where the app is.
    public enum Place: Equatable, Sendable {
        /// On the screen and in use.
        case active
        /// On the screen with something of the system's over it: a question, the
        /// switcher, or the moment of leaving.
        case inactive
        /// Behind another app.
        case background
    }

    /// A way of asking to go back.
    public enum Way: String, Equatable, Sendable {
        /// By the other app's identifier: a call that is not published.
        case identifier
        /// By the other app's address: the published call, for an app that has an
        /// address which only brings it forward.
        case address
    }

    /// What is true when the trip is looked at again.
    public struct Facts: Equatable, Sendable {
        public var place: Place
        /// The microphone is open for the trip's press.
        public var isListening: Bool
        /// The recording is over, or never began: refused, cancelled, or at its limit.
        public var recordingEnded: Bool
        /// The window is up and has not been asked to go.
        public var windowIsUp: Bool
        /// The system says a window could be put up now.
        public var windowIsPossible: Bool
        /// The window was asked for and refused, or this device has none.
        public var windowFailed: Bool
        /// Whether the app to go back to is known.
        public var host: HostPairing.Verdict
        /// The system's record of whose keyboard was last up can be read at all.
        public var canLearnHost: Bool
        /// The call that opens an app by its identifier is there.
        public var canOpenByIdentifier: Bool
        /// The app that is known has an address which only brings it forward.
        public var hasAddress: Bool

        public init(
            place: Place, isListening: Bool = false, recordingEnded: Bool = false,
            windowIsUp: Bool = false, windowIsPossible: Bool = false,
            windowFailed: Bool = false, host: HostPairing.Verdict = .nobody,
            canLearnHost: Bool = true, canOpenByIdentifier: Bool = true,
            hasAddress: Bool = false
        ) {
            self.place = place
            self.isListening = isListening
            self.recordingEnded = recordingEnded
            self.windowIsUp = windowIsUp
            self.windowIsPossible = windowIsPossible
            self.windowFailed = windowFailed
            self.host = host
            self.canLearnHost = canLearnHost
            self.canOpenByIdentifier = canOpenByIdentifier
            self.hasAddress = hasAddress
        }
    }

    public enum Effect: Equatable, Sendable {
        /// Put the window up. Answered by `windowIsUp` or `windowFailed` in later facts.
        case putWindowUp
        /// Ask to go back this way, and say `answered` if the call itself says no.
        case goBack(Way)
    }

    public enum Outcome: Equatable, Sendable {
        /// The app asked to go back, this way, and left the front.
        case wentBack(Way)
        /// The person left the app themselves before it had asked.
        case leftByHand
        /// The app stays in front, still recording, and says how to go back by hand.
        case stayed(Why)
        /// The recording ended in front of the person. There is nothing to go back for.
        case ended
    }

    /// Why the app did not go back by itself.
    public enum Why: String, Equatable, Sendable {
        /// The app to go back to is not known; `host` says in what way.
        case hostUnknown
        /// No window: refused, not possible in time, or none on this device.
        case noWindow
        /// The call by identifier is missing and the app has no address.
        case noWay
        /// It asked, by every way it has, and is still in front.
        case notObeyed
        /// The microphone was not listening in time.
        case microphoneSlow
        /// Something of the system's was over the app when it was time to ask.
        case covered
    }

    /// The address the keyboard opens the app by. **It says nothing and asks nothing**:
    /// any program on the phone can open it, so the app, opened by it, looks in the
    /// folder it shares with its keyboard and acts only on a fresh request found there.
    /// Which app the keyboard is in is never part of it, because the system may log an
    /// address.
    public static let appScheme = "sayingtype"
    public static let appAddress = "\(appScheme)://"

    /// How long the app is in front and in use before it asks to go back.
    public static let settle: TimeInterval = 0.5
    /// How long after asking the app may still be in front before the way is counted as
    /// not obeyed.
    public static let obeyWithin: TimeInterval = 0.7
    /// By when the microphone, the window and the name must all be there.
    ///
    /// **Three seconds, and it was 1.6**: on a cold start the window alone took 0.6 s
    /// to go up in a simulator, after a microphone that has to answer first. A trip
    /// that misses this by a little becomes a recording of the app's own, and whoever
    /// then goes back by hand finds the sentence on the app's list and not in their
    /// field. Waiting costs nothing that was said: the microphone is already open.
    public static let readyBy: TimeInterval = 3
    /// How long a trip may take in front, from its beginning to the app having gone
    /// back or saying that it has not, when each way is answered in its time: the
    /// wait, and then both ways.
    public static let longestInFront: TimeInterval = readyBy + 2 * obeyWithin
    /// How long after asking the app may be neither in use nor behind another app,
    /// which is how it looks while it is leaving, before the way is counted as not
    /// obeyed all the same.
    public static let longestLeaving: TimeInterval = 2 * obeyWithin

    /// The press of the keyboard's button that asked for the trip.
    public let press: UUID
    /// The process number the keyboard gave for the app it was in, or nil.
    public let host: Int32?
    /// When the trip began, by the clock that counts since the phone started.
    public let began: TimeInterval
    /// How long before that the button was pressed, by the request's own date: what
    /// opening the app took, which on a cold start is most of a trip. Nil when not
    /// given.
    public let pressedAgo: TimeInterval?

    public private(set) var outcome: Outcome?
    /// The ways tried, in order.
    public private(set) var tried: [Way] = []
    /// What was last known of the app to go back to.
    public private(set) var hostVerdict = HostPairing.Verdict.nobody
    /// Whether the system's record could be read at all.
    public private(set) var couldLearnHost = true

    // How long after the trip began each thing happened, in seconds. Nil when it did
    // not happen.
    public private(set) var listeningAfter: TimeInterval?
    public private(set) var windowAskedAfter: TimeInterval?
    public private(set) var windowUpAfter: TimeInterval?
    public private(set) var hostKnownAfter: TimeInterval?
    public private(set) var askedBackAfter: TimeInterval?
    public private(set) var leftAfter: TimeInterval?
    /// When a keyboard first said that it is there for the recording.
    public private(set) var takenAfter: TimeInterval?

    private var activeSince: TimeInterval?
    private var askedAt: TimeInterval?

    public init(
        press: UUID, host: Int32?, pressedAgo: TimeInterval? = nil, at now: TimeInterval
    ) {
        self.press = press
        self.host = host
        self.pressedAgo = pressedAgo
        began = now
    }

    /// Whether the trip is still to be looked at: neither gone back nor given up.
    public var isUnderWay: Bool { outcome == nil }

    /// The way that went, when one did.
    public var went: Way? {
        if case .wentBack(let way) = outcome { way } else { nil }
    }

    // MARK: - Looking again

    /// Looks at the trip again, a tenth of a second on or when something changed.
    public mutating func step(_ facts: Facts, at now: TimeInterval) -> [Effect] {
        let after = now - began
        if facts.isListening, listeningAfter == nil { listeningAfter = after }
        if facts.windowIsUp, windowUpAfter == nil { windowUpAfter = after }
        switch facts.place {
        case .active: if activeSince == nil { activeSince = now }
        case .inactive, .background: activeSince = nil
        }
        // The window, whatever becomes of the return.
        var effects: [Effect] = []
        if facts.isListening, !facts.recordingEnded, !facts.windowIsUp, !facts.windowFailed,
            windowAskedAfter == nil, facts.windowIsPossible, facts.place == .active
        {
            windowAskedAfter = after
            effects.append(.putWindowUp)
        }

        guard outcome == nil else {
            // Given up, and then left by hand: when is still worth knowing.
            if case .stayed = outcome, leftAfter == nil, facts.place == .background {
                leftAfter = after
            }
            return effects
        }
        hostVerdict = facts.host
        couldLearnHost = facts.canLearnHost
        if facts.host == .believed, hostKnownAfter == nil { hostKnownAfter = after }

        if facts.recordingEnded { return end(.ended) }

        if let askedAt, let way = tried.last {
            if facts.place == .background {
                leftAfter = after
                return end(.wentBack(way))
            }
            let waited = now - askedAt
            // An app that is in use again has not been obeyed. One with something of
            // the system's over it may be on its way, and is given longer.
            let limit = facts.place == .active ? Self.obeyWithin : Self.longestLeaving
            guard waited >= limit else { return effects }
            return effects + next(facts, at: now)
        }

        if facts.place == .background {
            leftAfter = after
            return end(.leftByHand)
        }
        // What cannot come is not waited for.
        if !facts.canLearnHost { return effects + end(.stayed(.hostUnknown)) }
        if facts.windowFailed, !facts.windowIsUp { return end(.stayed(.noWindow)) }

        let late = after > Self.readyBy
        if facts.isListening, facts.windowIsUp, facts.host == .believed,
            facts.place == .active, let activeSince,
            now - activeSince >= Self.settle || late
        {
            return effects + next(facts, at: now)
        }
        if late {
            if !facts.isListening { return effects + end(.stayed(.microphoneSlow)) }
            if !facts.windowIsUp { return effects + end(.stayed(.noWindow)) }
            if facts.host != .believed { return effects + end(.stayed(.hostUnknown)) }
            return effects + end(.stayed(.covered))
        }
        return effects
    }

    /// The call itself said no, at once: the next way, if there is one.
    public mutating func answered(_ way: Way, obeyed: Bool, facts: Facts, at now: TimeInterval)
        -> [Effect]
    {
        guard outcome == nil, !obeyed, tried.last == way else { return [] }
        return next(facts, at: now)
    }

    /// A keyboard said for the first time that it is there for the recording.
    public mutating func taken(at now: TimeInterval) {
        if takenAfter == nil { takenAfter = now - began }
    }

    /// The first way not yet tried, or the end of trying.
    private mutating func next(_ facts: Facts, at now: TimeInterval) -> [Effect] {
        var ways: [Way] = []
        if facts.canOpenByIdentifier { ways.append(.identifier) }
        if facts.hasAddress { ways.append(.address) }
        guard let way = ways.first(where: { !tried.contains($0) }) else {
            return end(.stayed(tried.isEmpty ? .noWay : .notObeyed))
        }
        tried.append(way)
        askedAt = now
        if askedBackAfter == nil { askedBackAfter = now - began }
        return [.goBack(way)]
    }

    private mutating func end(_ outcome: Outcome) -> [Effect] {
        self.outcome = outcome
        return []
    }
}

/// Whether what the system names is the app the keyboard was in.
///
/// The system keeps a record of the app whose keyboard was last up: its name and its
/// process number. **The record can be behind.** Another project found it naming an app
/// the person had left on 7 lines of 190, and in 4 of those it never caught up; read by
/// itself it would open the wrong app, and could put the sentence there. The keyboard,
/// for its part, knows the process number of the app it is in and not its name. So the
/// name is believed only when the two numbers are both known and the same: a wrong
/// answer becomes a missing one, which costs a swipe.
///
/// **A keyboard taking a recording is held to less**, because there the person has
/// already come back, by themselves or not: the same number, or either not known.
public enum HostPairing {

    public enum Verdict: Equatable, Sendable {
        /// The record names no app, or names this one.
        case nobody
        /// It names an app, and one of the two numbers is not known. Not believed.
        case unpaired
        /// It names an app with another number than the keyboard gave: somebody else's
        /// keyboard was the last one up, as far as the record goes. Not believed.
        case another
        /// It names an app, with the number the keyboard gave.
        case believed
    }

    /// - Parameters:
    ///   - named: the record names an app.
    ///   - isOwn: and that app is this one.
    ///   - seen: the process numbers the record gives for it. None when it gives none.
    ///   - said: the number the keyboard gave, or nil.
    public static func verdict(named: Bool, isOwn: Bool, seen: [Int32], said: Int32?)
        -> Verdict
    {
        guard named, !isOwn else { return .nobody }
        let known = seen.filter { $0 > 0 }
        guard let said, said > 0, !known.isEmpty else { return .unpaired }
        return known.contains(said) ? .believed : .another
    }

    /// Whether a keyboard in the app with process number `own` may take a recording
    /// that was asked for from the app with number `asked`.
    public static func sameApp(asked: Int32?, own: Int32?) -> Bool {
        guard let asked, let own else { return true }
        return asked == own
    }
}
