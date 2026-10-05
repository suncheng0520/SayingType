import Foundation

/// Decides what a press or a release of the dictation key means.
///
/// Holding a key down is the right interaction for a short phrase and the wrong one for a
/// paragraph, and which of those someone is about to say is not knowable in advance. So the
/// same key does both, chosen by how the first press ends: let go quickly and it latches,
/// hold it and it behaves as push-to-talk.
///
/// The threshold is the whole design. Too short and a deliberate quick phrase latches by
/// accident; too long and a tap feels unresponsive because the recording has already stopped
/// by the time the person expects it to have latched. 0.4 s sits above a tap and below the
/// shortest useful held phrase.
///
/// This is a value type with no timer, no dispatch queue and no AppKit, so the timing rules
/// can be tested exhaustively without a keyboard.
public struct PushToTalkPolicy: Equatable, Sendable {

    public enum Decision: Equatable, Sendable {
        /// Begin capturing audio.
        case start
        /// Stop capturing and transcribe what was captured.
        case stop
        /// Keep capturing with the key released. The next press stops it.
        case latch
        /// Key repeat, or an edge that does not apply in this phase.
        case ignore
    }

    public enum Phase: Equatable, Sendable {
        case idle
        /// Recording, key still down.
        case holding
        /// Recording, key released, waiting for the press that ends it.
        case latched
    }

    /// How a press and a release are read.
    public enum Style: Sendable, Equatable {
        /// Press starts, press stops. How long the key is held makes no difference.
        case toggle
        /// Hold to talk; a quick tap latches and the next press ends it.
        case holdOrLatch
    }

    public static let defaultLatchThreshold: TimeInterval = 0.4

    public private(set) var phase: Phase = .idle
    private var pressedAt: TimeInterval = 0
    private let latchThreshold: TimeInterval
    private let style: Style

    public init(
        style: Style = .toggle,
        latchThreshold: TimeInterval = PushToTalkPolicy.defaultLatchThreshold
    ) {
        self.style = style
        self.latchThreshold = latchThreshold
    }

    /// - Parameter now: a monotonic timestamp in seconds.
    public mutating func press(at now: TimeInterval) -> Decision {
        switch phase {
        case .idle:
            pressedAt = now
            // Toggle latches on the press itself. Waiting for the release to latch would
            // make the whole interaction depend on an event that is not guaranteed to
            // arrive: a missed key-up left the recording in .holding, where the next press
            // reads as key repeat and is ignored, so the dictation could never be stopped.
            // Nothing about a toggle needs the key-up, so it does not wait for one.
            phase = style == .toggle ? .latched : .holding
            return .start
        case .latched:
            // The press that ends a latched recording. Deliberately acts on the press rather
            // than the release, so the recording ends the moment the key goes down and
            // nothing said after that point is captured.
            phase = .idle
            return .stop
        case .holding:
            // Key repeat while held.
            return .ignore
        }
    }

    public mutating func release(at now: TimeInterval) -> Decision {
        switch phase {
        case .holding:
            if now - pressedAt < latchThreshold {
                phase = .latched
                return .latch
            }
            phase = .idle
            return .stop
        case .latched:
            // Either the release of the press that started a toggle, or the release of the
            // press that stopped one. Neither means anything.
            return .ignore
        case .idle:
            return .ignore
        }
    }

    /// Abandons any recording in progress, for a timeout or for teardown.
    public mutating func reset() {
        phase = .idle
    }

    public var isRecording: Bool { phase != .idle }
}
