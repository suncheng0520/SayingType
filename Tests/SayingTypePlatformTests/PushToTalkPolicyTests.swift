import Foundation
import Testing

@testable import SayingTypePlatform

@Suite("Push to talk, held or latched")
struct PushToTalkPolicyTests {

    @Test("Holding the key records until it is released")
    func holdThenRelease() {
        var policy = PushToTalkPolicy()
        #expect(policy.press(at: 0) == .start)
        #expect(policy.release(at: 3.0) == .stop)
        #expect(policy.phase == .idle)
    }

    @Test("A quick tap latches instead of stopping")
    func tapLatches() {
        var policy = PushToTalkPolicy()
        #expect(policy.press(at: 0) == .start)
        #expect(policy.release(at: 0.1) == .latch)
        #expect(policy.phase == .latched)
        #expect(policy.isRecording)
    }

    @Test("A second tap ends a latched recording, on the press")
    func secondTapStops() {
        var policy = PushToTalkPolicy()
        _ = policy.press(at: 0)
        _ = policy.release(at: 0.1)
        #expect(policy.press(at: 9.0) == .stop)
        #expect(policy.phase == .idle)
        // The release of that same press must not start anything.
        #expect(policy.release(at: 9.05) == .ignore)
        #expect(policy.phase == .idle)
    }

    @Test("Key repeat while held changes nothing")
    func keyRepeatIgnored() {
        var policy = PushToTalkPolicy()
        #expect(policy.press(at: 0) == .start)
        #expect(policy.press(at: 0.1) == .ignore)
        #expect(policy.press(at: 0.2) == .ignore)
        #expect(policy.phase == .holding)
        #expect(policy.release(at: 2.0) == .stop)
    }

    @Test("The boundary belongs to holding, not to latching")
    func thresholdBoundary() {
        var policy = PushToTalkPolicy(latchThreshold: 0.4)
        _ = policy.press(at: 0)
        #expect(policy.release(at: 0.4) == .stop)

        var other = PushToTalkPolicy(latchThreshold: 0.4)
        _ = other.press(at: 0)
        #expect(other.release(at: 0.399) == .latch)
    }

    @Test("A release with no press does nothing")
    func strayRelease() {
        var policy = PushToTalkPolicy()
        #expect(policy.release(at: 1.0) == .ignore)
        #expect(policy.phase == .idle)
    }

    @Test("Latch, stop, then hold again works")
    func mixedModes() {
        var policy = PushToTalkPolicy()
        _ = policy.press(at: 0)
        #expect(policy.release(at: 0.1) == .latch)
        #expect(policy.press(at: 5.0) == .stop)
        _ = policy.release(at: 5.05)
        #expect(policy.press(at: 6.0) == .start)
        #expect(policy.release(at: 9.0) == .stop)
    }

    @Test("Reset abandons a latched recording")
    func resetClears() {
        var policy = PushToTalkPolicy()
        _ = policy.press(at: 0)
        _ = policy.release(at: 0.1)
        #expect(policy.isRecording)
        policy.reset()
        #expect(policy.phase == .idle)
        #expect(!policy.isRecording)
    }
}
