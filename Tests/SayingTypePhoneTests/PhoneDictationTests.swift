import Foundation
import Testing

@testable import SayingTypePhone

@Suite("One button on the phone: a tap begins, a tap ends")
struct PhoneDictationTests {

    typealias Effect = PhoneDictation.Effect

    /// A recording that is listening, and the number of its opening.
    private func listening() -> (PhoneDictation, Int) {
        var dictation = PhoneDictation()
        let effects = dictation.tap(engineIsReady: true)
        #expect(effects == [.openMicrophone(take: dictation.take)])
        #expect(dictation.microphoneAnswered(take: dictation.take, opened: true).isEmpty)
        #expect(dictation.phase == .listening)
        return (dictation, dictation.take)
    }

    @Test("a tap opens the microphone, its answer listens, a tap ends and recognises")
    func wholeSentence() {
        var (dictation, _) = listening()
        #expect(dictation.tap(engineIsReady: true) == [.finishRecording])
        #expect(dictation.phase == .recognising)
        #expect(!dictation.acceptsTap)
        dictation.recognitionEnded()
        #expect(dictation.phase == .idle)
        #expect(dictation.acceptsTap)
    }

    @Test("with the engine not ready a tap says so and opens nothing")
    func engineNotReady() {
        var dictation = PhoneDictation()
        #expect(dictation.tap(engineIsReady: false) == [.say(.engineNotReady)])
        #expect(dictation.phase == .idle)
        #expect(dictation.take == 0)
    }

    @Test("a second tap before the microphone answers gives the recording up, unheard")
    func tapWhileOpening() {
        var dictation = PhoneDictation()
        _ = dictation.tap(engineIsReady: true)
        #expect(dictation.tap(engineIsReady: true) == [.discardRecording])
        #expect(dictation.phase == .idle)
    }

    @Test("the answer to an opening that was given up is not taken for the next one's")
    func staleAnswer() {
        var dictation = PhoneDictation()
        _ = dictation.tap(engineIsReady: true)
        let first = dictation.take
        _ = dictation.tap(engineIsReady: true)
        // Given up; its answer comes late and means nothing.
        #expect(dictation.microphoneAnswered(take: first, opened: true).isEmpty)
        #expect(dictation.phase == .idle)

        // And a third tap begins another, whose own answer is the one that counts.
        #expect(dictation.tap(engineIsReady: true) == [.openMicrophone(take: first + 1)])
        #expect(dictation.microphoneAnswered(take: first, opened: true).isEmpty)
        #expect(dictation.phase == .opening)
        #expect(
            dictation.microphoneAnswered(take: first + 1, opened: false)
                == [.say(.microphoneRefused)])
        #expect(dictation.phase == .idle)
    }

    @Test("a microphone that will not open is said, and the next tap tries again")
    func refused() {
        var dictation = PhoneDictation()
        _ = dictation.tap(engineIsReady: true)
        #expect(
            dictation.microphoneAnswered(take: dictation.take, opened: false)
                == [.say(.microphoneRefused)])
        #expect(dictation.phase == .idle)
        #expect(dictation.tap(engineIsReady: true) == [.openMicrophone(take: 2)])
    }

    @Test("an answer that comes twice changes nothing the second time")
    func answeredTwice() {
        var (dictation, take) = listening()
        #expect(dictation.microphoneAnswered(take: take, opened: false).isEmpty)
        #expect(dictation.phase == .listening)
    }

    @Test("the limit ends the recording and recognises what was heard, and says so")
    func limit() {
        var (dictation, _) = listening()
        #expect(dictation.limitReached() == [.finishRecording, .say(.limitReached)])
        #expect(dictation.phase == .recognising)
        // Only a recording that is listening has a limit to reach.
        #expect(dictation.limitReached().isEmpty)
        var idle = PhoneDictation()
        #expect(idle.limitReached().isEmpty)
    }

    @Test("an interruption while listening recognises what was heard; while opening, nothing was")
    func interruption() {
        var (heard, _) = listening()
        #expect(heard.interrupted() == [.finishRecording, .say(.interrupted)])
        #expect(heard.phase == .recognising)

        var opening = PhoneDictation()
        _ = opening.tap(engineIsReady: true)
        #expect(opening.interrupted() == [.discardRecording, .say(.interrupted)])
        #expect(opening.phase == .idle)

        var idle = PhoneDictation()
        #expect(idle.interrupted().isEmpty)
        heard.recognitionEnded()
        #expect(heard.interrupted().isEmpty)
    }

    @Test("while the last sentence is being recognised a tap does nothing, and loses nothing")
    func tapWhileRecognising() {
        var (dictation, _) = listening()
        _ = dictation.tap(engineIsReady: true)
        #expect(dictation.tap(engineIsReady: true).isEmpty)
        #expect(dictation.interrupted().isEmpty)
        #expect(dictation.phase == .recognising)
    }

    @Test("an engine's answer when nothing was being recognised changes nothing")
    func strayAnswer() {
        var (dictation, _) = listening()
        dictation.recognitionEnded()
        #expect(dictation.phase == .listening)
    }

    // MARK: - The button's face, and the clock

    @Test("the button is red only while the microphone is open")
    func face() {
        var dictation = PhoneDictation()
        #expect(dictation.face(engineIsReady: true) == .ready)
        #expect(dictation.face(engineIsReady: false) == .notReady)
        _ = dictation.tap(engineIsReady: true)
        #expect(dictation.phase == .opening)
        #expect(dictation.face(engineIsReady: true) == .busy)
        _ = dictation.microphoneAnswered(take: dictation.take, opened: true)
        #expect(dictation.face(engineIsReady: true) == .listening)
        // Whatever becomes of the engine meanwhile, an open microphone is red.
        #expect(dictation.face(engineIsReady: false) == .listening)
        _ = dictation.tap(engineIsReady: true)
        #expect(dictation.phase == .recognising)
        #expect(dictation.face(engineIsReady: true) == .busy)
        dictation.recognitionEnded()
        #expect(dictation.face(engineIsReady: true) == .ready)
    }

    @Test(
        "the clock says how long, and in the last fifteen seconds how long is left",
        arguments: [
            (0, "0:00"), (0.9, "0:00"), (12, "0:12"), (12.99, "0:12"), (61, "1:01"),
            (104.9, "1:44"), (105, "還剩 15 秒"), (105.01, "還剩 15 秒"), (106, "還剩 14 秒"),
            (119.2, "還剩 1 秒"), (120, "還剩 0 秒"), (131, "還剩 0 秒"),
        ] as [(TimeInterval, String)])
    func clock(elapsed: TimeInterval, words: String) {
        #expect(PhoneDictation.clock(elapsed, of: PhoneDictation.usualLimit) == words)
    }

    @Test("a longer limit moves the last fifteen seconds, and nothing else")
    func clockOfAnotherLimit() {
        #expect(PhoneDictation.clock(110, of: 300) == "1:50")
        #expect(PhoneDictation.clock(284.5, of: 300) == "4:44")
        #expect(PhoneDictation.clock(285, of: 300) == "還剩 15 秒")
    }
}
