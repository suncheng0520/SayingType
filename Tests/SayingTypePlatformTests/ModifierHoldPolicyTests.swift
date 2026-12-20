import Foundation
import Testing

@testable import SayingTypePlatform

@Suite("Holding a modifier on its own to dictate")
struct ModifierHoldPolicyTests {

    /// Ticks every 50 ms from `from` up to and including `to`, with the poll reporting the
    /// key as `down`, and returns every decision that was not `.ignore`.
    private func tick(
        _ policy: inout ModifierHoldPolicy, from: TimeInterval, to: TimeInterval,
        down: Bool = true
    ) -> [ModifierHoldPolicy.Decision] {
        var decisions: [ModifierHoldPolicy.Decision] = []
        var now = from
        while now <= to + 0.0001 {
            let decision = policy.tick(at: now, modifierIsDown: down)
            if decision != .ignore { decisions.append(decision) }
            now += 0.05
        }
        return decisions
    }

    // MARK: - The hold itself

    @Test("Held alone past the threshold, it starts; released, it stops")
    func holdStartsThenReleaseStops() {
        var policy = ModifierHoldPolicy()
        #expect(policy.modifierDown(at: 0, alone: true) == .prepare)
        #expect(policy.phase == .pending)
        #expect(tick(&policy, from: 0.05, to: 0.45).isEmpty)
        #expect(policy.tick(at: 0.5, modifierIsDown: true) == .start)
        #expect(policy.isRecording)
        #expect(policy.modifierUp(at: 4.0) == .stop)
        #expect(policy.phase == .idle)
    }

    @Test("It starts once, however long the key stays down")
    func startsOnlyOnce() {
        var policy = ModifierHoldPolicy()
        _ = policy.modifierDown(at: 0, alone: true)
        #expect(tick(&policy, from: 0.05, to: 5.0) == [.start])
    }

    @Test("A tap shorter than the threshold starts nothing, and is abandoned")
    func tapDoesNothing() {
        var policy = ModifierHoldPolicy()
        _ = policy.modifierDown(at: 0, alone: true)
        #expect(tick(&policy, from: 0.05, to: 0.2).isEmpty)
        #expect(policy.modifierUp(at: 0.2) == .abandon)
        #expect(policy.phase == .idle)
        // A timer that fires after the release must not start anything.
        #expect(policy.tick(at: 0.6, modifierIsDown: false) == .ignore)
        #expect(!policy.needsTicks)
    }

    @Test("The threshold is configurable")
    func customThreshold() {
        var policy = ModifierHoldPolicy(threshold: 3.0)
        _ = policy.modifierDown(at: 0, alone: true)
        #expect(tick(&policy, from: 0.05, to: 2.95).isEmpty)
        #expect(policy.tick(at: 3.0, modifierIsDown: true) == .start)
    }

    // MARK: - Shortcuts must never become dictation

    @Test("A key pressed before the threshold makes it a shortcut, for the whole press")
    func chordBeforeThreshold() {
        var policy = ModifierHoldPolicy()
        _ = policy.modifierDown(at: 0, alone: true)
        #expect(policy.otherInput() == .abandon)
        // Still holding Command long after Command-C: nothing may start.
        #expect(tick(&policy, from: 0.05, to: 3.0).isEmpty)
        #expect(policy.modifierUp(at: 3.0) == .ignore)
    }

    @Test("Pressed while another modifier is already held, it never arms")
    func notAloneNeverArms() {
        var policy = ModifierHoldPolicy()
        #expect(policy.modifierDown(at: 0, alone: false) == .ignore)
        #expect(!policy.needsTicks)
        #expect(tick(&policy, from: 0.05, to: 3.0).isEmpty)
    }

    @Test("A key pressed after recording began discards it rather than ending it")
    func keyDuringRecordingCancels() {
        var policy = ModifierHoldPolicy()
        _ = policy.modifierDown(at: 0, alone: true)
        #expect(tick(&policy, from: 0.05, to: 0.6) == [.start])
        #expect(policy.otherInput() == .cancel)
        // The key is still down. Neither the hold nor its release may do anything more.
        #expect(tick(&policy, from: 0.65, to: 3.0).isEmpty)
        #expect(policy.modifierUp(at: 3.0) == .ignore)
        #expect(policy.otherInput() == .ignore)
    }

    @Test("A click during a hold is a shortcut, unless it takes hold of the indicator")
    func clickOnTheIndicator() {
        var policy = ModifierHoldPolicy()
        _ = policy.modifierDown(at: 0, alone: true)
        // The last notice may still be there to take hold of before this hold is one.
        #expect(policy.mouseDown(onIndicator: true) == .ignore)
        #expect(tick(&policy, from: 0.05, to: 0.6) == [.start])
        // Dragged while dictating, and the sentence ends as any other does.
        #expect(policy.mouseDown(onIndicator: true) == .ignore)
        #expect(policy.isRecording)
        #expect(tick(&policy, from: 0.65, to: 2.0).isEmpty)
        #expect(policy.modifierUp(at: 2.0) == .stop)

        // Anywhere else it is a Command-click, before the threshold and after it.
        _ = policy.modifierDown(at: 5, alone: true)
        #expect(policy.mouseDown(onIndicator: false) == .abandon)
        _ = policy.modifierDown(at: 10, alone: true)
        #expect(tick(&policy, from: 10.05, to: 10.6) == [.start])
        #expect(policy.mouseDown(onIndicator: false) == .cancel)
    }

    @Test("Ordinary typing with the key up is ignored")
    func typingWhileIdle() {
        var policy = ModifierHoldPolicy()
        #expect(policy.otherInput() == .ignore)
        #expect(policy.phase == .idle)
        #expect(!policy.needsTicks)
    }

    // MARK: - A release that never arrives

    @Test("A lost release is caught by the poll, and ends the recording")
    func lostReleaseWhileRecording() {
        var policy = ModifierHoldPolicy()
        _ = policy.modifierDown(at: 0, alone: true)
        #expect(tick(&policy, from: 0.05, to: 0.6) == [.start])
        // No modifierUp. The poll starts reporting the key up.
        #expect(policy.tick(at: 2.0, modifierIsDown: false) == .stop)
        #expect(policy.phase == .idle)
    }

    @Test("A lost release before the threshold is caught too, and nothing starts")
    func lostReleaseWhilePending() {
        var policy = ModifierHoldPolicy()
        _ = policy.modifierDown(at: 0, alone: true)
        #expect(policy.tick(at: 0.05, modifierIsDown: true) == .ignore)
        #expect(policy.tick(at: 0.10, modifierIsDown: false) == .abandon)
        #expect(policy.phase == .idle)
        #expect(tick(&policy, from: 0.15, to: 3.0, down: false).isEmpty)
    }

    @Test("A poll that never reports the key down is not believed")
    func untrustedPollDoesNotEndTheHold() {
        var policy = ModifierHoldPolicy()
        _ = policy.modifierDown(at: 0, alone: true)
        // The poll says "up" throughout, which cannot be right: the key just went down.
        // Believing it would end every recording as it began, so the events decide.
        #expect(tick(&policy, from: 0.05, to: 2.0, down: false) == [.start])
        #expect(policy.isRecording)
        #expect(policy.modifierUp(at: 2.5) == .stop)
    }

    @Test("Trust in the poll does not carry over from one press to the next")
    func pollTrustIsPerPress() {
        var policy = ModifierHoldPolicy()
        _ = policy.modifierDown(at: 0, alone: true)
        _ = policy.tick(at: 0.05, modifierIsDown: true)
        _ = policy.modifierUp(at: 0.1)

        _ = policy.modifierDown(at: 10, alone: true)
        // First reading of the new press is "up". On the earlier press's trust that would
        // end this one before it began.
        #expect(policy.tick(at: 10.05, modifierIsDown: false) == .ignore)
        #expect(policy.phase == .pending)
    }

    @Test("A second key-down with no release between starts the press over")
    func repeatedDownRestartsThePress() {
        var policy = ModifierHoldPolicy()
        _ = policy.modifierDown(at: 0, alone: true)
        // The release at 0.2 was lost; the person presses again at 0.4.
        #expect(policy.modifierDown(at: 0.4, alone: true) == .prepare)
        // Measured from the first press this would start at 0.5, after 0.1 s of holding.
        #expect(policy.tick(at: 0.5, modifierIsDown: true) == .ignore)
        #expect(policy.tick(at: 0.95, modifierIsDown: true) == .start)
    }

    // MARK: - Getting ready before the hold is known to be one

    /// The microphone is opened when the key goes down, so that it is listening by the
    /// time the hold is recognised. Whatever was opened for a press that came to nothing
    /// has to be closed again, every time, or a microphone is left on.
    @Test("Every press that might be a hold ends in a start or in being abandoned")
    func prepareIsAlwaysAnswered() {
        typealias Decision = ModifierHoldPolicy.Decision
        let endings: [(String, (inout ModifierHoldPolicy) -> Decision, Decision)] = [
            ("released early", { $0.modifierUp(at: 0.2) }, .abandon),
            ("another key", { $0.otherInput() }, .abandon),
            ("the poll saw it come up", { $0.tick(at: 0.2, modifierIsDown: false) }, .abandon),
            ("held", { $0.tick(at: 0.5, modifierIsDown: true) }, .start),
            (
                "pressed again beside another key", { $0.modifierDown(at: 0.3, alone: false) },
                .abandon
            ),
        ]
        for (name, ending, expected) in endings {
            var policy = ModifierHoldPolicy()
            #expect(policy.modifierDown(at: 0, alone: true) == .prepare, "\(name)")
            _ = policy.tick(at: 0.05, modifierIsDown: true)
            #expect(ending(&policy) == expected, "\(name)")
        }
    }

    @Test("A press that is part of a chord is never prepared for")
    func aChordIsNotPreparedFor() {
        var policy = ModifierHoldPolicy()
        #expect(policy.modifierDown(at: 0, alone: false) == .ignore)
        #expect(policy.modifierUp(at: 0.2) == .ignore)
    }

    @Test("Nothing is abandoned twice, and nothing after a recording has begun")
    func abandonedOnce() {
        var policy = ModifierHoldPolicy()
        _ = policy.modifierDown(at: 0, alone: true)
        #expect(policy.otherInput() == .abandon)
        #expect(policy.otherInput() == .ignore)
        #expect(policy.modifierUp(at: 0.3) == .ignore)

        _ = policy.modifierDown(at: 5, alone: true)
        #expect(tick(&policy, from: 5.05, to: 5.6) == [.start])
        #expect(policy.modifierUp(at: 6) == .stop)
        #expect(policy.modifierUp(at: 6.1) == .ignore)
    }

    // MARK: - Ended from outside

    @Test("After a reset the rest of the same hold does nothing")
    func resetSpendsThePress() {
        var policy = ModifierHoldPolicy()
        _ = policy.modifierDown(at: 0, alone: true)
        #expect(tick(&policy, from: 0.05, to: 0.6) == [.start])
        // The app could not record, or the time limit ended it.
        policy.reset()
        #expect(!policy.needsTicks)
        #expect(tick(&policy, from: 0.65, to: 3.0).isEmpty)
        #expect(policy.otherInput() == .ignore)
        #expect(policy.modifierUp(at: 3.0) == .ignore)
    }

    @Test("The next press after any ending works normally")
    func nextPressWorks() {
        var policy = ModifierHoldPolicy()
        _ = policy.modifierDown(at: 0, alone: true)
        _ = tick(&policy, from: 0.05, to: 0.6)
        _ = policy.otherInput()
        _ = policy.modifierUp(at: 1.0)

        _ = policy.modifierDown(at: 5.0, alone: true)
        #expect(tick(&policy, from: 5.05, to: 5.6) == [.start])
        #expect(policy.modifierUp(at: 7.0) == .stop)
    }
}
