import Foundation

/// A delete key held down: when the next character goes.
///
/// One goes at the press, as with any key. Held, nothing more goes for `delay`, and then
/// one every `interval` until the finger lifts.
///
/// **A delete that does not stop eats somebody's text**, so this is careful three ways.
/// One character for one asking, however late the asking comes: a clock that was held up
/// for a second does not make up for it afterwards with ten at once, when the finger may
/// have lifted meanwhile and the lift is still waiting to be heard. It ends by itself
/// `longest` after the press whatever happens, with the key still down or a lift that
/// never arrived. And a clock that runs backwards ends it.
///
/// **One character at a time, never a word.** A word would mean reading the text before
/// the cursor, and the keyboard reads nothing of what is typed around it.
///
/// A value with no clock and no text field, so that it is tested without a finger. The
/// keyboard asks `next` when to look again and `due` whether a character goes.
public struct HeldDelete: Equatable, Sendable {

    /// How long the key is held before it repeats.
    public static let delay: TimeInterval = 0.5
    /// How long between one repeat and the next.
    public static let interval: TimeInterval = 0.1
    /// How long after the press it stops by itself.
    public static let longest: TimeInterval = 10

    /// When the key went down. Nil when it is not held.
    private var began: Date?
    /// When the last character went.
    private var last: Date?

    public init() {}

    public var isHeld: Bool { began != nil }

    /// The key went down: one character goes now.
    public mutating func pressed(at now: Date) {
        began = now
        last = now
    }

    /// The finger lifted, the touch was cancelled, or the keyboard is no longer in front
    /// of anybody.
    public mutating func released() {
        began = nil
        last = nil
    }

    /// When the next character is due, or nil when none is: the key is not held, or
    /// `longest` would be over by then.
    public var next: Date? {
        guard let began, let last else { return nil }
        let at = max(began.addingTimeInterval(Self.delay), last.addingTimeInterval(Self.interval))
        return at <= began.addingTimeInterval(Self.longest) ? at : nil
    }

    /// Whether one character goes now. Asked when `next` has come, and safe to ask at
    /// any other time.
    public mutating func due(at now: Date) -> Bool {
        guard let began else { return false }
        guard let next, now >= began, now <= began.addingTimeInterval(Self.longest) else {
            released()
            return false
        }
        guard now >= next else { return false }
        last = now
        return true
    }
}
