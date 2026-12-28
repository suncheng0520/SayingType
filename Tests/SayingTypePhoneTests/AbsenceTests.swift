import Testing

@testable import SayingTypePhone

@Suite("A sentence the engine could not finish because the app had left the screen")
struct AbsenceTests {

    @Test("with the app on the screen all along, a failure is a failure")
    func neverAway() {
        var absence = Absence()
        absence.sentenceBegan()
        #expect(absence.afterFailure(isSecondAttempt: false) == .believeIt)
    }

    @Test("a failure while the app is away keeps the sound for its return")
    func failedWhileAway() {
        var absence = Absence()
        absence.sentenceBegan()
        absence.left(sentenceInHand: true)
        #expect(absence.afterFailure(isSecondAttempt: false) == .keepForReturn)
    }

    @Test("a failure reported after the app is back is tried again at once")
    func failedAfterReturning() {
        var absence = Absence()
        absence.sentenceBegan()
        absence.left(sentenceInHand: true)
        // The engine was stopped while the app was away and says so only now.
        absence.returned()
        #expect(absence.afterFailure(isSecondAttempt: false) == .tryAgainNow)
    }

    @Test("the second failure of the same sound is believed, wherever the app is")
    func onlyOnce() {
        var absence = Absence()
        absence.sentenceBegan()
        absence.left(sentenceInHand: true)
        #expect(absence.afterFailure(isSecondAttempt: true) == .believeIt)
        absence.returned()
        #expect(absence.afterFailure(isSecondAttempt: true) == .believeIt)
    }

    @Test("leaving with no sentence in hand excuses nothing afterwards")
    func awayWithNothingInHand() {
        var absence = Absence()
        absence.left(sentenceInHand: false)
        absence.returned()
        absence.sentenceBegan()
        #expect(absence.afterFailure(isSecondAttempt: false) == .believeIt)
    }

    @Test("an absence during one sentence is no excuse for the next")
    func nextSentence() {
        var absence = Absence()
        absence.sentenceBegan()
        absence.left(sentenceInHand: true)
        absence.returned()
        absence.sentenceEnded()
        #expect(absence.afterFailure(isSecondAttempt: false) == .believeIt)

        absence.left(sentenceInHand: true)
        absence.returned()
        // A recording begun without the last one having been ended.
        absence.sentenceBegan()
        #expect(absence.afterFailure(isSecondAttempt: false) == .believeIt)
    }

    @Test("a recording that leaves with the window: a failure is said, as while standing by")
    func behindTheWindow() {
        // One that came by a trip: the app leaves the front with its window up and the
        // recording goes on, as one the key begins while the app stands by does.
        var absence = Absence()
        absence.sentenceBegan()
        absence.left(sentenceInHand: true, goesOnBehindWindow: true)
        #expect(!absence.isOnScreen)
        #expect(!absence.wasAwayDuringSentence)
        // The keyboard is waiting for it: said, and not kept until somebody opens the app.
        #expect(absence.afterFailure(isSecondAttempt: false) == .believeIt)

        // Without the window the leaving ends the recording, and excuses a failure.
        var ended = Absence()
        ended.sentenceBegan()
        ended.left(sentenceInHand: true, goesOnBehindWindow: false)
        #expect(ended.afterFailure(isSecondAttempt: false) == .keepForReturn)

        // And no sentence in hand excuses nothing, window or not.
        var idle = Absence()
        idle.left(sentenceInHand: false, goesOnBehindWindow: true)
        idle.sentenceBegan()
        #expect(idle.afterFailure(isSecondAttempt: false) == .believeIt)
    }

    @Test("leaving a second time, while the kept sound waits, still keeps it")
    func awayTwice() {
        var absence = Absence()
        absence.sentenceBegan()
        absence.left(sentenceInHand: true)
        absence.returned()
        absence.left(sentenceInHand: true)
        #expect(absence.isOnScreen == false)
        #expect(absence.afterFailure(isSecondAttempt: false) == .keepForReturn)
    }
}
