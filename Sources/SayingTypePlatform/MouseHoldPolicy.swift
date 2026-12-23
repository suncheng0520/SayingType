import CoreGraphics
import Foundation

/// Decides when a mouse button held still means "dictate, hands free", and when a
/// recording begun that way is asked to end.
///
/// The left button is pressed all day for every other reason there is, so a press only
/// counts once four things are true: nothing else was held when it went down, it was the
/// first click and not the second of a double click, the pointer has not moved since, and
/// it has stayed down past the threshold. The first click of a double click selects
/// nothing; the second selects a word, and what is dictated would be typed over it.
///
/// **Movement ends the gesture for the rest of that press.** The count does not begin
/// again when the pointer stops, because the presses that pause are drags: a file held
/// over a folder until it opens, a window held at the edge of the screen, a scroll bar or
/// a window's edge held still, a selection drawn out and then held. Only a press that has
/// not moved since it went down can become a recording. The same holds for any key, any
/// other button and the scroll wheel during the press.
///
/// Nothing is shown before `ringDelay`, so an ordinary click never shows anything. From
/// then a ring fills until the threshold, and **the threshold begins the recording, with
/// the button still down** (2026-12-22, at the user's word: it used to wait for the
/// release). Letting go afterwards, whenever, changes nothing. It is a click like any
/// other and reaches the application, which puts its cursor where the press was: that is
/// where the text will go.
///
/// **Once the recording has begun, movement no longer gives anything up**: what was said
/// is never thrown away by a move. With the button still down that move is a drag to the
/// application under the pointer, which selects from where the press was, and the
/// dictation will be typed over the selection. Nothing here prevents it; the left button
/// is never withheld. A press held still past the threshold and then dragged, a scroll
/// thumb or a title bar, begins a recording that goes on, which Escape discards.
///
/// The microphone is asked for `prepareLead` before the threshold, which is about as long
/// as one takes to open, so that it is listening when the threshold comes. Whoever does
/// that must undo it: `prepare` is always followed by `start` or by `abandon`, unless
/// `reset` is called in between. A recording that cannot begin at the threshold is not
/// begun later in the same press: whoever is told `start` calls `reset`, and the press is
/// over for this policy.
///
/// Once recording, nothing is held. Clicks go on reaching what they are for, and none of
/// them ends or discards anything. Two presses of the middle button within the system's
/// double-click interval end the recording, and what was said is typed, the left button
/// down or not.
///
/// A value type with no timer and no event tap, so that every ordering of events can be
/// tested without a mouse.
public struct MouseHoldPolicy: Equatable, Sendable {

    public enum Decision: Equatable, Sendable {
        /// The press has been still long enough to show the ring by the pointer.
        case ring
        /// The threshold is near. Open the microphone, and show nothing more.
        case prepare
        /// The threshold has passed, the button perhaps still down. Begin the hands-free
        /// recording.
        case start
        /// The press came to nothing after the ring was shown. Take away what `ring` and
        /// `prepare` did.
        case abandon
        /// The middle button was clicked twice. End the recording, and type what was said.
        case end
        /// Nothing to do.
        case ignore
    }

    public enum Phase: Equatable, Sendable {
        case idle
        /// The button is down and still, and nothing is shown yet.
        case pressed
        /// The ring is shown and filling.
        case ringing
        /// A recording that began this way is under way. The button that began it may
        /// still be down, and nothing it does matters to the recording.
        case recording
    }

    /// How long the button is held still, in seconds, as a person may choose it.
    public static let offeredSeconds = [2, 3, 4, 5]
    public static let usualSeconds = 3

    /// Long enough that a press which waits for a menu, or a slow click, shows nothing.
    public static let ringDelay: TimeInterval = 0.8
    /// About as long as a microphone takes to open, with room to spare.
    public static let prepareLead: TimeInterval = 1
    /// How far the pointer may slip, in points, before the press is a drag. The same as
    /// the indicator's, below which a drag has not put it anywhere.
    public static let slack: CGFloat = 3

    public private(set) var phase: Phase = .idle
    /// How long a press must be held still. A change applies from the next press.
    public var threshold: TimeInterval
    /// Where the press went down, in screen points, and when, while one is live.
    public private(set) var pressedAt: TimeInterval = 0
    public private(set) var pressPoint: CGPoint = .zero
    /// The threshold of the press that is live, which a change does not touch.
    public private(set) var pressThreshold: TimeInterval = 0
    private var hasPrepared = false
    /// Whether polling the button has reported it down during this press: the same
    /// distrust of a poll that has never agreed with the events as `ModifierHoldPolicy`.
    private var pollHasSeenButtonDown = false
    /// When the middle button was last pressed during the recording.
    private var middlePressedAt: TimeInterval?
    /// When the left button last came up, whatever it was doing then: the release of the
    /// press that began a recording counts too, so that the press after it is told a
    /// following click or not as any other is.
    public private(set) var lastRelease: TimeInterval = -.infinity

    public init(threshold: TimeInterval = TimeInterval(MouseHoldPolicy.usualSeconds)) {
        self.threshold = threshold
    }

    /// When the microphone is asked for during a press: shortly before the threshold, and
    /// never before the ring.
    public var prepareAt: TimeInterval {
        max(Self.ringDelay, pressThreshold - Self.prepareLead)
    }

    /// Whether a press is the second click of a double click, or a later one: told by the
    /// count the system puts on the event, and, in case it says nothing, by how soon it
    /// came after the last release.
    ///
    /// - Parameters:
    ///   - clickState: the event's own count, 1 for a first click and 0 when unknown.
    ///   - sinceRelease: seconds since the left button last came up.
    ///   - doubleClick: the system's double-click interval.
    public static func isFollowingClick(
        clickState: Int64, sinceRelease: TimeInterval, doubleClick: TimeInterval
    ) -> Bool {
        clickState > 1 || sinceRelease <= doubleClick
    }

    /// Whether a press now is the second click of a double click, or a later one, after
    /// the last release this policy was told of.
    public func isFollowingClick(
        clickState: Int64, at now: TimeInterval, doubleClick: TimeInterval
    ) -> Bool {
        Self.isFollowingClick(
            clickState: clickState, sinceRelease: now - lastRelease, doubleClick: doubleClick)
    }

    /// The left button went down.
    ///
    /// - Parameters:
    ///   - now: a monotonic timestamp in seconds.
    ///   - point: where, in screen points.
    ///   - eligible: false for a press that may never begin a recording: with a modifier
    ///     held, the second click of a double click, on one of the app's own windows, or
    ///     while something is being recorded already.
    public mutating func buttonDown(at now: TimeInterval, point: CGPoint, eligible: Bool)
        -> Decision
    {
        switch phase {
        case .recording:
            // A click during a hands-free recording is for whatever it landed on.
            return .ignore
        case .idle, .pressed, .ringing:
            // From any but idle, the release in between was lost: the person has let go
            // and pressed again, whatever the events said. What was shown goes.
            let wasShown = phase == .ringing
            phase = .idle
            if eligible {
                phase = .pressed
                pressedAt = now
                pressPoint = point
                pressThreshold = threshold
                hasPrepared = false
                pollHasSeenButtonDown = false
            }
            return wasShown ? .abandon : .ignore
        }
    }

    /// The left button came up.
    public mutating func buttonUp(at now: TimeInterval) -> Decision {
        lastRelease = now
        switch phase {
        case .idle, .recording:
            // During a recording, the release of the press that began it, or of any click:
            // the application's, and nothing to the recording.
            return .ignore
        case .pressed:
            // An ordinary click. Nothing was shown, and nothing is said.
            phase = .idle
            return .ignore
        case .ringing:
            phase = .idle
            return .abandon
        }
    }

    /// The pointer is here with the left button down. Before the threshold a move past
    /// the slack gives the press up; after it, it is the application's drag, and nothing
    /// to the recording.
    public mutating func pointerMoved(to point: CGPoint) -> Decision {
        guard isPressed, hypot(point.x - pressPoint.x, point.y - pressPoint.y) > Self.slack
        else { return .ignore }
        return giveUp()
    }

    /// A key, a modifier, another button or the scroll wheel, during a press.
    public mutating func otherInput() -> Decision {
        isPressed ? giveUp() : .ignore
    }

    /// The middle button went down.
    ///
    /// - Parameter doubleClick: the longest time between the two presses of a double
    ///   click, which is the system's own, `NSEvent.doubleClickInterval`.
    public mutating func middleDown(at now: TimeInterval, doubleClick: TimeInterval)
        -> Decision
    {
        switch phase {
        case .recording:
            if let first = middlePressedAt, now - first <= doubleClick {
                phase = .idle
                middlePressedAt = nil
                return .end
            }
            middlePressedAt = now
            return .ignore
        case .pressed, .ringing:
            return giveUp()
        case .idle:
            return .ignore
        }
    }

    /// Called repeatedly while `needsTicks` is true.
    ///
    /// - Parameters:
    ///   - now: a monotonic timestamp in seconds.
    ///   - buttonIsDown: what polling the left button reports right now.
    ///   - pointer: where the pointer is right now, in screen points.
    public mutating func tick(at now: TimeInterval, buttonIsDown: Bool, pointer: CGPoint)
        -> Decision
    {
        guard isPressed else { return .ignore }
        if buttonIsDown {
            pollHasSeenButtonDown = true
        } else if pollHasSeenButtonDown {
            return buttonUp(at: now)
        }
        let moved = pointerMoved(to: pointer)
        guard moved == .ignore, isPressed else { return moved }
        // One step at a time, in order, so that a tick that comes late still says each.
        let held = now - pressedAt
        switch phase {
        case .pressed where held >= Self.ringDelay:
            phase = .ringing
            return .ring
        case .ringing where !hasPrepared && held >= prepareAt:
            hasPrepared = true
            return .prepare
        case .ringing where hasPrepared && held >= pressThreshold:
            phase = .recording
            middlePressedAt = nil
            return .start
        default:
            return .ignore
        }
    }

    /// The recording this press began could not begin, or has ended some other way: by a
    /// click on the indicator, Escape, a key, or the limit. Whatever the button still does
    /// in that press is nothing to this policy.
    public mutating func reset() {
        phase = .idle
        middlePressedAt = nil
    }

    /// Whether `tick` should be called, and where the pointer is matters: only while a
    /// press is live and has not yet begun anything.
    public var needsTicks: Bool { isPressed }

    public var isRecording: Bool { phase == .recording }

    private var isPressed: Bool {
        phase == .pressed || phase == .ringing
    }

    /// The press is no longer a hold, and will not become one before it is let go.
    private mutating func giveUp() -> Decision {
        let wasShown = phase == .ringing
        phase = .idle
        return wasShown ? .abandon : .ignore
    }
}
