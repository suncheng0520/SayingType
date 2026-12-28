/// What becomes of a sentence when the app leaves the screen before the engine has done
/// with it.
///
/// A phone stops an app that is not on its screen. The recording ends there and what was
/// heard is given to the engine, but the engine may be stopped too, and then it answers
/// with an error that says nothing about what was said. Called a failed recognition, that
/// would throw away a sentence that nothing was wrong with, and nothing but the person
/// is to do that.
///
/// So a failure that follows an absence is not believed the first time. The sound is
/// still in memory: if the app is back on the screen it is given to the engine again at
/// once, and if not it is kept until the app returns. A second failure is a failure.
///
/// **What this cannot do is survive the app being ended while it is away**, which a phone
/// short of memory may do. The sound is only in memory, because writing what was said to
/// disk is something a person asks for, and that sentence is lost.
///
/// A value with no screen and no engine in it, so that the orders in which leaving,
/// returning and failing can arrive are tested without a phone.
public struct Absence: Equatable, Sendable {

    public enum AfterFailure: Equatable, Sendable {
        /// Nothing excuses it: say that recognition failed.
        case believeIt
        /// The app was away and is back: give the engine the same sound again.
        case tryAgainNow
        /// The app is away: keep the sound, and try again when it returns.
        case keepForReturn
    }

    public private(set) var isOnScreen = true
    /// Whether the app left the screen while the sentence in hand was being heard or
    /// recognised.
    public private(set) var wasAwayDuringSentence = false

    public init() {}

    /// A recording begins. What happened to the sentence before it is no excuse for this
    /// one.
    public mutating func sentenceBegan() {
        wasAwayDuringSentence = false
    }

    /// The app is no longer on the screen.
    ///
    /// **A recording that goes on behind the app's window is not excused by the
    /// leaving.** That is one that came by a trip and leaves with the window up: from
    /// there it is a sentence like any the keyboard begins while the app stands by,
    /// with the app kept running by its window, and a failure is said to the keyboard
    /// that waits for it. Kept for the app's return, it would hold the keyboard's
    /// button with nothing said until somebody opened the app.
    ///
    /// - Parameters:
    ///   - sentenceInHand: whether one is being heard or recognised now.
    ///   - goesOnBehindWindow: and it is a recording that leaves with the window.
    public mutating func left(sentenceInHand: Bool, goesOnBehindWindow: Bool = false) {
        isOnScreen = false
        if sentenceInHand, !goesOnBehindWindow { wasAwayDuringSentence = true }
    }

    /// The app is on the screen again.
    public mutating func returned() {
        isOnScreen = true
    }

    /// The engine answered with an error, and not with text or with silence.
    ///
    /// - Parameter isSecondAttempt: whether this was the same sound given a second time.
    public func afterFailure(isSecondAttempt: Bool) -> AfterFailure {
        guard wasAwayDuringSentence, !isSecondAttempt else { return .believeIt }
        return isOnScreen ? .tryAgainNow : .keepForReturn
    }

    /// The sentence is done with: typed, found to be silence, or failed and said so.
    public mutating func sentenceEnded() {
        wasAwayDuringSentence = false
    }
}
