import Foundation

/// Decides when holding a modifier key on its own means "start dictating".
///
/// A modifier is the most comfortable key to hold and the worst one to listen to, because it
/// is already held all day for other reasons. So a press only counts once three things are
/// true: nothing else was held when it went down, nothing else was pressed while it stayed
/// down, and it stayed down past the threshold. Anything else was a shortcut, and a shortcut
/// must never be mistaken for speech.
///
/// The same rule keeps applying after the recording has begun. Someone who hesitates over
/// Command for half a second and then presses C meant to copy, not to dictate, so a key or a
/// click during the hold discards the recording rather than ending it. That also makes
/// Escape work without a rule of its own. The one click that does not is on the indicator.
///
/// The threshold is the trade. Shorter and a slow shortcut flashes the indicator; longer and
/// every sentence starts with a wait. 0.5 s sits above a deliberate tap and a quick chord,
/// and below the point where waiting is noticeable.
///
/// It also says when a press might become a hold, which is the moment the key goes down
/// alone, and when it turns out not to have been one. A microphone takes about as long to
/// open as the threshold lasts, so opening it at the first of those has it listening by
/// the time the hold is recognised. Whoever does that must undo it at the second: `prepare`
/// is always followed by `start` or by `abandon`, unless `reset` is called in between.
///
/// A value type with no timer and no event tap, so every ordering of events can be tested
/// without a keyboard.
public struct ModifierHoldPolicy: Equatable, Sendable {

    public enum Decision: Equatable, Sendable {
        /// The key went down alone and may be held. Get ready, and show nothing.
        case prepare
        /// It was a tap or a shortcut after all. Undo what `prepare` did.
        case abandon
        /// The hold has lasted long enough. Begin capturing audio.
        case start
        /// The key was released. Transcribe what was captured.
        case stop
        /// The hold turned out to be a shortcut. Throw the recording away.
        case cancel
        /// Nothing to do.
        case ignore
    }

    public enum Phase: Equatable, Sendable {
        case idle
        /// The key is down and alone, and the threshold has not passed yet.
        case pending
        /// Recording, key still down.
        case recording
    }

    public static let defaultThreshold: TimeInterval = 0.5

    public private(set) var phase: Phase = .idle
    private var pressedAt: TimeInterval = 0
    /// Whether polling the key state has reported the key down during this press.
    ///
    /// The release event is the one thing this interaction cannot work without, and it is
    /// not guaranteed to arrive: the toggle shortcut was changed for exactly that reason. So
    /// the key's state is also polled, and a poll that says "up" ends the press. But a poll
    /// is only believed once it has agreed with the events at least once. If it never
    /// reports the key down, it is not describing this keyboard, and acting on it would end
    /// every recording the moment it began.
    private var pollHasSeenKeyDown = false
    private let threshold: TimeInterval

    public init(threshold: TimeInterval = ModifierHoldPolicy.defaultThreshold) {
        self.threshold = threshold
    }

    /// The modifier went down.
    ///
    /// - Parameters:
    ///   - now: a monotonic timestamp in seconds.
    ///   - alone: false when another modifier was already held, which makes this the second
    ///     key of a chord rather than the start of a hold.
    public mutating func modifierDown(at now: TimeInterval, alone: Bool) -> Decision {
        switch phase {
        case .recording:
            // Modifiers do not repeat, so a second key-down means the release in between
            // was lost. The recording is left to end by the poll or the time limit rather
            // than guessed at here.
            return .ignore
        case .idle, .pending:
            // From .pending this is also a lost release. Starting over is right: the person
            // has let go and pressed again, whatever the events said.
            let wasPending = phase == .pending
            pressedAt = now
            pollHasSeenKeyDown = false
            // A press that is part of a chord simply never becomes pending. There is no
            // separate state for "down but disqualified" because nothing would distinguish
            // it from idle: only a pending press can start a recording.
            phase = alone ? .pending : .idle
            if alone { return .prepare }
            return wasPending ? .abandon : .ignore
        }
    }

    /// The modifier came up.
    public mutating func modifierUp(at now: TimeInterval) -> Decision {
        defer { phase = .idle }
        switch phase {
        case .recording: return .stop
        case .pending: return .abandon
        case .idle: return .ignore
        }
    }

    /// Any other key, another modifier, or a mouse button went down.
    public mutating func otherInput() -> Decision {
        defer { phase = .idle }
        switch phase {
        case .recording: return .cancel
        case .pending: return .abandon
        case .idle: return .ignore
        }
    }

    /// A mouse button went down.
    ///
    /// A click during a hold is a Command-click, meant for whatever it landed on, and is
    /// other input like any key. Except on the indicator, which is there because of the
    /// hold and can be dragged: a press it takes reaches nothing that could have wanted a
    /// Command-click, and counting it threw away the sentence of whoever moved it.
    public mutating func mouseDown(onIndicator: Bool) -> Decision {
        onIndicator ? .ignore : otherInput()
    }

    /// Called repeatedly while `needsTicks` is true.
    ///
    /// - Parameters:
    ///   - now: a monotonic timestamp in seconds.
    ///   - modifierIsDown: what polling the key state reports right now.
    public mutating func tick(at now: TimeInterval, modifierIsDown: Bool) -> Decision {
        guard phase != .idle else { return .ignore }
        if modifierIsDown {
            pollHasSeenKeyDown = true
        } else if pollHasSeenKeyDown {
            return modifierUp(at: now)
        }
        if phase == .pending, now - pressedAt >= threshold {
            phase = .recording
            return .start
        }
        return .ignore
    }

    /// The recording this press started could not begin, or was ended by something else,
    /// such as the time limit. The key may still be down, and that is fine: a press that is
    /// no longer pending cannot start anything, so the same hold cannot record twice.
    public mutating func reset() {
        phase = .idle
    }

    /// Whether `tick` should be called: only while a press is live.
    public var needsTicks: Bool { phase != .idle }

    public var isRecording: Bool { phase == .recording }
}
