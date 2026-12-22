import CoreGraphics
import Foundation
import Testing

@testable import SayingTypePlatform

@Suite("Holding the mouse still to dictate, hands free")
struct MouseHoldPolicyTests {

    private let here = CGPoint(x: 400, y: 300)
    private let doubleClick: TimeInterval = 0.5

    /// Ticks every 50 ms from `from` up to and including `to`, with the button down and
    /// the pointer where it is, and returns every decision that was not `.ignore`.
    private func tick(
        _ policy: inout MouseHoldPolicy, from: TimeInterval, to: TimeInterval,
        down: Bool = true, at pointer: CGPoint? = nil
    ) -> [MouseHoldPolicy.Decision] {
        var decisions: [MouseHoldPolicy.Decision] = []
        var now = from
        while now <= to + 0.0001 {
            let decision = policy.tick(at: now, buttonIsDown: down, pointer: pointer ?? here)
            if decision != .ignore { decisions.append(decision) }
            now += 0.05
        }
        return decisions
    }

    /// A press at `here` held still until `until`, with what it decided.
    private func held(
        until: TimeInterval, threshold: TimeInterval = 3
    ) -> (MouseHoldPolicy, [MouseHoldPolicy.Decision]) {
        var policy = MouseHoldPolicy(threshold: threshold)
        #expect(policy.buttonDown(at: 0, point: here, eligible: true) == .ignore)
        let decisions = tick(&policy, from: 0.05, to: until)
        return (policy, decisions)
    }

    // MARK: - The hold

    @Test("held still past the threshold it rings, prepares and arms, and letting go starts")
    func holdStartsOnRelease() {
        var (policy, decisions) = held(until: 3.2)
        #expect(decisions == [.ring, .prepare, .arm])
        #expect(policy.phase == .armed)
        #expect(policy.buttonUp(at: 3.3) == .start)
        #expect(policy.isRecording)
        #expect(!policy.needsTicks)
    }

    @Test("each step comes when it should")
    func timing() {
        var policy = MouseHoldPolicy(threshold: 3)
        _ = policy.buttonDown(at: 0, point: here, eligible: true)
        #expect(tick(&policy, from: 0.05, to: 0.75).isEmpty)
        #expect(policy.tick(at: 0.8, buttonIsDown: true, pointer: here) == .ring)
        #expect(tick(&policy, from: 0.85, to: 1.95).isEmpty)
        #expect(policy.tick(at: 2.0, buttonIsDown: true, pointer: here) == .prepare)
        #expect(tick(&policy, from: 2.05, to: 2.95).isEmpty)
        #expect(policy.tick(at: 3.0, buttonIsDown: true, pointer: here) == .arm)
        // Held on after that, nothing more happens until it is let go of.
        #expect(tick(&policy, from: 3.05, to: 10).isEmpty)
        #expect(policy.buttonUp(at: 10) == .start)
    }

    @Test("the microphone is asked for a second before the threshold, and never before the ring")
    func prepareTime() {
        for seconds in MouseHoldPolicy.offeredSeconds {
            var (policy, _) = held(until: 0.1, threshold: TimeInterval(seconds))
            #expect(policy.prepareAt == max(MouseHoldPolicy.ringDelay, TimeInterval(seconds) - 1))
            let rest = tick(&policy, from: 0.15, to: TimeInterval(seconds) + 0.2)
            #expect(rest == [.ring, .prepare, .arm], "\(seconds) s")
        }
    }

    @Test("a tick that comes late still says every step, in order")
    func lateTick() {
        var policy = MouseHoldPolicy(threshold: 3)
        _ = policy.buttonDown(at: 0, point: here, eligible: true)
        #expect(policy.tick(at: 4, buttonIsDown: true, pointer: here) == .ring)
        #expect(policy.tick(at: 4.01, buttonIsDown: true, pointer: here) == .prepare)
        #expect(policy.tick(at: 4.02, buttonIsDown: true, pointer: here) == .arm)
    }

    @Test("a change of threshold applies from the next press")
    func thresholdChange() {
        var policy = MouseHoldPolicy(threshold: 3)
        _ = policy.buttonDown(at: 0, point: here, eligible: true)
        policy.threshold = 5
        #expect(tick(&policy, from: 0.05, to: 3.1) == [.ring, .prepare, .arm])
        _ = policy.buttonUp(at: 3.2)
        policy.reset()
        _ = policy.buttonDown(at: 10, point: here, eligible: true)
        #expect(tick(&policy, from: 10.05, to: 14.9) == [.ring, .prepare])
        #expect(policy.tick(at: 15, buttonIsDown: true, pointer: here) == .arm)
    }

    // MARK: - What must never begin a recording

    @Test("an ordinary click shows nothing and says nothing")
    func ordinaryClick() {
        var policy = MouseHoldPolicy()
        _ = policy.buttonDown(at: 0, point: here, eligible: true)
        #expect(tick(&policy, from: 0.05, to: 0.15).isEmpty)
        #expect(policy.buttonUp(at: 0.15) == .ignore)
        #expect(policy.phase == .idle)
        #expect(!policy.needsTicks)
    }

    @Test("a press let go of before the threshold takes the ring away and starts nothing")
    func letGoTooSoon() {
        for until in [0.9, 2.1, 2.95] {
            var (policy, _) = held(until: until)
            #expect(policy.buttonUp(at: until + 0.01) == .abandon, "\(until)")
            #expect(policy.phase == .idle)
            #expect(tick(&policy, from: until + 0.05, to: 5, down: false).isEmpty)
        }
    }

    @Test("moving before the ring shows nothing, and after it takes the ring away")
    func movingGivesUp() {
        var policy = MouseHoldPolicy()
        _ = policy.buttonDown(at: 0, point: here, eligible: true)
        #expect(policy.pointerMoved(to: CGPoint(x: here.x + 10, y: here.y)) == .ignore)
        #expect(policy.phase == .idle)

        var (shown, _) = held(until: 1.0)
        #expect(shown.pointerMoved(to: CGPoint(x: here.x, y: here.y - 10)) == .abandon)
        var (armed, _) = held(until: 3.1)
        #expect(armed.pointerMoved(to: CGPoint(x: here.x - 10, y: here.y)) == .abandon)
        #expect(armed.buttonUp(at: 3.5) == .ignore)
        #expect(!armed.isRecording)
    }

    @Test("a slip within a few points is still a press held still")
    func slip() {
        var policy = MouseHoldPolicy()
        _ = policy.buttonDown(at: 0, point: here, eligible: true)
        let slipped = CGPoint(x: here.x + 2, y: here.y + 2)
        #expect(policy.pointerMoved(to: slipped) == .ignore)
        #expect(tick(&policy, from: 0.05, to: 3.05, at: slipped) == [.ring, .prepare, .arm])
    }

    /// The person who asked for this said that a long press may be a drag, and a drag must
    /// never begin dictation. These are the drags that stop and wait with the button down.
    @Test(
        "a drag that stops and waits never begins anything, however long it waits",
        arguments: [
            // A file held over a folder until it springs open: moved at once, then still.
            [(0.1, 80.0), (0.3, 160.0)],
            // A window held at the edge of the screen.
            [(0.5, 600.0)],
            // A scroll bar or a window's edge, moved a little and held.
            [(1.2, 4.0)],
            // A selection drawn out after the ring had appeared, and held.
            [(1.5, 30.0)],
            // And after the hold was long enough, before letting go.
            [(3.5, 12.0)],
        ])
    func pausedDrag(moves: [(TimeInterval, Double)]) {
        var policy = MouseHoldPolicy(threshold: 3)
        _ = policy.buttonDown(at: 0, point: here, eligible: true)
        var now = 0.05
        var pointer = here
        var decisions: [MouseHoldPolicy.Decision] = []
        for (at, distance) in moves {
            decisions += tick(&policy, from: now, to: at - 0.05)
            pointer = CGPoint(x: here.x + distance, y: here.y)
            decisions.append(policy.pointerMoved(to: pointer))
            now = at
        }
        // Then it stays where it went, far past the threshold.
        decisions += tick(&policy, from: now + 0.05, to: 20, at: pointer)
        decisions.append(policy.buttonUp(at: 20))
        #expect(!decisions.contains(.start))
        #expect(!decisions.contains(.arm) || decisions.last(where: { $0 != .ignore }) == .abandon)
        #expect(policy.phase == .idle)
        // Nothing shown is left on screen: whatever was shown was taken away.
        let shown = decisions.contains(.ring)
        #expect(shown == decisions.contains(.abandon))
    }

    @Test("movement the events missed is found by the poll, for the rest of the press")
    func movementFoundByPoll() {
        var policy = MouseHoldPolicy()
        _ = policy.buttonDown(at: 0, point: here, eligible: true)
        let away = CGPoint(x: here.x + 50, y: here.y)
        #expect(tick(&policy, from: 0.05, to: 0.5, at: away).isEmpty)
        // Back where it began, it still does not count.
        #expect(tick(&policy, from: 0.55, to: 5, at: here).isEmpty)
        #expect(policy.buttonUp(at: 5) == .ignore)
    }

    @Test("a key, a modifier, another button or the wheel during the press gives it up")
    func otherInputGivesUp() {
        for until in [0.3, 1.0, 3.1] {
            var (policy, _) = held(until: until)
            let expected: MouseHoldPolicy.Decision = until < 0.8 ? .ignore : .abandon
            #expect(policy.otherInput() == expected, "\(until)")
            #expect(tick(&policy, from: until + 0.05, to: 6).isEmpty)
            #expect(policy.buttonUp(at: 6) == .ignore)
        }
        var (middle, _) = held(until: 1.0)
        #expect(middle.middleDown(at: 1.05, doubleClick: doubleClick) == .abandon)
        #expect(middle.phase == .idle)
    }

    @Test("a press that may not begin anything is never watched")
    func ineligible() {
        var policy = MouseHoldPolicy()
        #expect(policy.buttonDown(at: 0, point: here, eligible: false) == .ignore)
        #expect(!policy.needsTicks)
        #expect(tick(&policy, from: 0.05, to: 5).isEmpty)
        #expect(policy.buttonUp(at: 5) == .ignore)
    }

    @Test("the second click of a double click is told from a first, with or without its count")
    func followingClick() {
        // The system's own count.
        #expect(MouseHoldPolicy.isFollowingClick(clickState: 2, sinceRelease: 9, doubleClick: 0.5))
        #expect(MouseHoldPolicy.isFollowingClick(clickState: 3, sinceRelease: 9, doubleClick: 0.5))
        // An event that says nothing, soon after a release.
        #expect(
            MouseHoldPolicy.isFollowingClick(clickState: 0, sinceRelease: 0.3, doubleClick: 0.5))
        #expect(
            MouseHoldPolicy.isFollowingClick(clickState: 1, sinceRelease: 0.5, doubleClick: 0.5))
        // A first click.
        #expect(
            !MouseHoldPolicy.isFollowingClick(clickState: 1, sinceRelease: 0.6, doubleClick: 0.5))
        #expect(
            !MouseHoldPolicy.isFollowingClick(
                clickState: 0, sinceRelease: .infinity, doubleClick: 0.5))
    }

    // MARK: - Lost events

    @Test("a lost release after the threshold is caught by the poll, and starts")
    func lostReleaseArmed() {
        var (policy, _) = held(until: 3.2)
        #expect(policy.tick(at: 3.25, buttonIsDown: false, pointer: here) == .start)
        #expect(policy.isRecording)
    }

    @Test("a lost release before the threshold is caught too, and nothing starts")
    func lostReleaseEarly() {
        var (policy, _) = held(until: 1.0)
        #expect(policy.tick(at: 1.05, buttonIsDown: false, pointer: here) == .abandon)
        #expect(policy.phase == .idle)
    }

    @Test("a poll that never reports the button down is not believed")
    func distrustedPoll() {
        var policy = MouseHoldPolicy()
        _ = policy.buttonDown(at: 0, point: here, eligible: true)
        #expect(tick(&policy, from: 0.05, to: 3.05, down: false) == [.ring, .prepare, .arm])
    }

    @Test("a second press with no release between takes away what the first showed")
    func secondPress() {
        var (policy, _) = held(until: 1.0)
        #expect(policy.buttonDown(at: 1.5, point: here, eligible: true) == .abandon)
        #expect(policy.phase == .pressed)
        #expect(tick(&policy, from: 1.55, to: 2.25).isEmpty)
        #expect(policy.tick(at: 2.35, buttonIsDown: true, pointer: here) == .ring)
    }

    @Test("every press that rang ends in a start or in being abandoned, and prepare comes once")
    func everyPreparationIsUndone() {
        let endings: [(inout MouseHoldPolicy) -> MouseHoldPolicy.Decision] = [
            { $0.buttonUp(at: 9) },
            { $0.otherInput() },
            { $0.pointerMoved(to: CGPoint(x: 0, y: 0)) },
            { $0.middleDown(at: 9, doubleClick: 0.5) },
            { $0.buttonDown(at: 9, point: .zero, eligible: true) },
            { $0.tick(at: 9, buttonIsDown: false, pointer: CGPoint(x: 400, y: 300)) },
        ]
        for until in [2.1, 3.1] {
            for (index, ending) in endings.enumerated() {
                var (policy, decisions) = held(until: until)
                #expect(decisions.filter { $0 == .prepare }.count == 1)
                let last = ending(&policy)
                let fine: Set<MouseHoldPolicy.Decision> =
                    until > 3 && (index == 0 || index == 5) ? [.start] : [.abandon]
                #expect(fine.contains(last), "ending \(index) after \(until) s gave \(last)")
            }
        }
    }

    // MARK: - The recording, hands free

    private func recording() -> MouseHoldPolicy {
        var (policy, _) = held(until: 3.1)
        _ = policy.buttonUp(at: 3.2)
        return policy
    }

    @Test("clicks, keys and the wheel during the recording neither end nor discard it")
    func clicksDuringRecording() {
        var policy = recording()
        #expect(policy.buttonDown(at: 5, point: here, eligible: true) == .ignore)
        #expect(tick(&policy, from: 5.05, to: 12).isEmpty)
        #expect(policy.buttonUp(at: 12) == .ignore)
        #expect(policy.otherInput() == .ignore)
        #expect(policy.pointerMoved(to: .zero) == .ignore)
        #expect(policy.isRecording)
    }

    @Test("two clicks of the middle button within the interval end it")
    func middleDoubleClick() {
        var policy = recording()
        #expect(policy.middleDown(at: 10, doubleClick: doubleClick) == .ignore)
        #expect(policy.middleDown(at: 10.4, doubleClick: doubleClick) == .end)
        #expect(policy.phase == .idle)
        // The next press is an ordinary one again.
        #expect(policy.buttonDown(at: 11, point: here, eligible: true) == .ignore)
        #expect(policy.phase == .pressed)
    }

    @Test("two clicks of the middle button further apart do not, and a third may")
    func middleTooSlow() {
        var policy = recording()
        #expect(policy.middleDown(at: 10, doubleClick: doubleClick) == .ignore)
        #expect(policy.middleDown(at: 10.6, doubleClick: doubleClick) == .ignore)
        #expect(policy.isRecording)
        #expect(policy.middleDown(at: 11.0, doubleClick: doubleClick) == .end)
    }

    @Test("a middle click from before the recording does not count toward the two")
    func middleBefore() {
        var policy = MouseHoldPolicy()
        #expect(policy.middleDown(at: 0, doubleClick: doubleClick) == .ignore)
        _ = policy.buttonDown(at: 0.1, point: here, eligible: true)
        _ = tick(&policy, from: 0.15, to: 3.2)
        #expect(policy.buttonUp(at: 3.25) == .start)
        #expect(policy.middleDown(at: 3.3, doubleClick: doubleClick) == .ignore)
        #expect(policy.isRecording)
    }

    @Test("after a reset, a first middle click is a first one")
    func resetForgetsMiddle() {
        var policy = recording()
        _ = policy.middleDown(at: 10, doubleClick: doubleClick)
        policy.reset()
        #expect(policy.phase == .idle)
        #expect(policy.middleDown(at: 10.2, doubleClick: doubleClick) == .ignore)
    }

    @Test("middle clicks outside a recording begun this way do nothing")
    func middleIdle() {
        var policy = MouseHoldPolicy()
        #expect(policy.middleDown(at: 0, doubleClick: doubleClick) == .ignore)
        #expect(policy.middleDown(at: 0.1, doubleClick: doubleClick) == .ignore)
        #expect(policy.phase == .idle)
    }
}

@Suite("Keeping the middle button from the application")
struct MiddleButtonGateTests {

    typealias Ledger = MiddleButtonGate.Ledger

    @Test("while the app is alive, the middle button is withheld, press, drag and release")
    func withholds() {
        var ledger = Ledger(openedAt: 0, lasting: 330)
        for (event, at) in [(Ledger.Event.down, 1.0), (.dragged, 1.1), (.up, 1.2)] {
            ledger.lastBeat = at - 0.2
            let verdict = ledger.pass(event, at: at)
            #expect(verdict.withhold)
            #expect(!verdict.goes)
            #expect(verdict.failure == nil)
        }
        #expect(ledger.presses == 1)
    }

    @Test("an app that has stopped answering gets the button back, and keeps giving it")
    func failsOpenOnStall() {
        var ledger = Ledger(openedAt: 0, lasting: 330)
        ledger.lastBeat = 10
        #expect(ledger.pass(.down, at: 11.9).withhold)
        #expect(ledger.pass(.up, at: 11.95).withhold)
        let stalled = ledger.pass(.down, at: 12.1)
        #expect(!stalled.withhold)
        #expect(stalled.failure != nil)
        // Said once; and passing on even once the app answers again, so that no
        // application sees a release without its press.
        ledger.lastBeat = 12.5
        let after = ledger.pass(.up, at: 12.6)
        #expect(!after.withhold)
        #expect(after.failure == nil)
    }

    @Test("past its deadline everything passes and the gate goes")
    func deadline() {
        var ledger = Ledger(openedAt: 0, lasting: 330)
        ledger.lastBeat = 330
        #expect(!ledger.shouldGo(at: 329))
        #expect(ledger.shouldGo(at: 331))
        let late = ledger.pass(.down, at: 331)
        #expect(!late.withhold)
        #expect(late.failure != nil)
    }

    @Test("closed with the button up, it goes at once")
    func closedUp() {
        var ledger = Ledger(openedAt: 0, lasting: 330)
        ledger.closedAt = 5
        #expect(ledger.shouldGo(at: 5))
    }

    @Test("closed by the second press, it stays to withhold that press's release, then goes")
    func closedDown() {
        var ledger = Ledger(openedAt: 0, lasting: 330)
        ledger.lastBeat = 5
        #expect(ledger.pass(.down, at: 5.0).withhold)
        ledger.closedAt = 5.01
        #expect(!ledger.shouldGo(at: 5.05))
        let release = ledger.pass(.up, at: 5.1)
        #expect(release.withhold)
        #expect(release.goes)
    }

    @Test("closed with a release that never comes, it goes all the same")
    func closedReleaseLost() {
        var ledger = Ledger(openedAt: 0, lasting: 330)
        ledger.lastBeat = 5
        _ = ledger.pass(.down, at: 5.0)
        ledger.closedAt = 5.01
        #expect(!ledger.shouldGo(at: 6.5))
        #expect(ledger.shouldGo(at: 7.1))
    }
}
