import Testing

@testable import SayingTypePhone

@Suite("Which opening of the microphone is running")
struct MicrophoneOpeningsTests {

    @Test("An opening nobody gave up may happen")
    func opens() {
        var openings = MicrophoneOpenings()
        #expect(openings.mayOpen(1))
        openings.opened(1)
        #expect(openings.running == 1)
    }

    @Test("Given up before it arrived, an opening never happens")
    func givenUpFirst() {
        var openings = MicrophoneOpenings()
        // The person is still reading the system's question when the recording is
        // given up: there is nothing to close.
        let closes = openings.giveUp(1)
        #expect(closes == false)
        #expect(openings.mayOpen(1) == false)
        #expect(openings.running == nil)
    }

    @Test("Given up after it arrived, the microphone is closed")
    func givenUpAfter() {
        var openings = MicrophoneOpenings()
        openings.opened(1)
        let closes = openings.giveUp(1)
        #expect(closes)
        #expect(openings.running == nil)
        #expect(openings.mayOpen(1) == false)
    }

    @Test("Giving up an earlier opening leaves a later one listening")
    func laterIsLeftAlone() {
        var openings = MicrophoneOpenings()
        openings.opened(1)
        openings.opened(2)
        // The late word that the first was given up, after the second has begun.
        let closes = openings.giveUp(1)
        #expect(closes == false)
        #expect(openings.running == 2)
        #expect(openings.mayOpen(3))
    }

    @Test("The opening after one given up may happen")
    func nextMayOpen() {
        var openings = MicrophoneOpenings()
        _ = openings.giveUp(1)
        #expect(openings.mayOpen(2))
        openings.opened(2)
        #expect(openings.running == 2)
    }

    @Test("An earlier opening that arrives after a later one does not take its place")
    func outOfOrder() {
        var openings = MicrophoneOpenings()
        _ = openings.giveUp(1)
        openings.opened(2)
        // The first arrives at last. It may not open, and so it touches nothing.
        #expect(openings.mayOpen(1) == false)
        #expect(openings.running == 2)
    }

    @Test("Giving up twice is giving up once")
    func twice() {
        var openings = MicrophoneOpenings()
        openings.opened(1)
        let closes = openings.giveUp(1)
        #expect(closes)
        let closesAgain = openings.giveUp(1)
        #expect(closesAgain == false)
        #expect(openings.givenUp == 1)
    }

    @Test("Giving up an earlier opening does not bring back one given up later")
    func givenUpNeverGoesBack() {
        var openings = MicrophoneOpenings()
        _ = openings.giveUp(3)
        _ = openings.giveUp(1)
        #expect(openings.givenUp == 3)
        #expect(openings.mayOpen(2) == false)
        #expect(openings.mayOpen(4))
    }

    @Test("A microphone closed at the end of a recording is not running")
    func closedAtTheEnd() {
        var openings = MicrophoneOpenings()
        openings.opened(1)
        openings.closed()
        #expect(openings.running == nil)
        // Nothing to close, and the next may open.
        let closes = openings.giveUp(1)
        #expect(closes == false)
        #expect(openings.mayOpen(2))
    }
}
