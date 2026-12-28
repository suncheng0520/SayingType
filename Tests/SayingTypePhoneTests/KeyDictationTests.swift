import Foundation
import Testing

@testable import SayingTypePhone

@Suite("The keyboard's microphone key: a press begins, a press ends, its own sentence is typed")
struct KeyDictationTests {

    typealias Effect = KeyDictation.Effect

    private let press = UUID()
    private let noon = Date(timeIntervalSinceReferenceDate: 800_000_000)

    private func after(_ seconds: TimeInterval) -> Date { noon.addingTimeInterval(seconds) }

    /// What the app says, standing by unless told otherwise.
    private func app(
        _ doing: StandbyState.Doing, for press: UUID? = nil, standing: Bool = true
    ) -> StandbyState {
        StandbyState(date: noon, standing: standing, doing: doing, press: press)
    }

    /// A keyboard that has seen the app standing by.
    private func ready() -> KeyDictation {
        var key = KeyDictation()
        #expect(key.appSaid(app(.idle), age: 0.2, at: noon).isEmpty)
        #expect(key.appStandsBy)
        #expect(key.remark == nil)
        return key
    }

    /// A keyboard the app is listening for.
    private func listening() -> KeyDictation {
        var key = ready()
        #expect(key.pressed(at: noon, press: press) == [.sayThere, .ask(.start, press)])
        #expect(key.appSaid(app(.listening, for: press), age: 0, at: after(0.2)).isEmpty)
        #expect(key.phase == .listening(press))
        return key
    }

    /// A keyboard whose recording has ended, waiting for its sentence until six seconds
    /// after `stopped`.
    private func awaiting(stopped: TimeInterval = 5) -> KeyDictation {
        var key = listening()
        #expect(key.pressed(at: after(stopped)) == [.ask(.stop, press)])
        #expect(
            key.phase == .awaiting(press, until: after(stopped + KeyDictation.longestSentence)))
        return key
    }

    // MARK: - A whole sentence

    @Test("press, the app listens, press, the app recognises, and the sentence is typed")
    func wholeSentence() {
        var key = ready()
        #expect(key.face == .ready)
        #expect(key.pressed(at: noon, press: press) == [.sayThere, .ask(.start, press)])
        #expect(key.face == .busy)
        #expect(key.appSaid(app(.opening, for: press), age: 0, at: after(0.05)).isEmpty)
        #expect(key.appSaid(app(.listening, for: press), age: 0, at: after(0.2)).isEmpty)
        #expect(key.phase == .listening(press))
        #expect(key.tick(isOnScreen: true, at: after(1)) == [.sayThere])

        #expect(key.pressed(at: after(5)) == [.ask(.stop, press)])
        #expect(key.face == .busy)
        #expect(key.appSaid(app(.recognising, for: press), age: 0, at: after(5.1)).isEmpty)
        #expect(key.looked(answers: nil, isOnScreen: true, at: after(5.1)).isEmpty)
        #expect(key.tick(isOnScreen: true, at: after(5.5)) == [.sayThere])

        #expect(key.appSaid(app(.idle), age: 0, at: after(5.8)).isEmpty)
        #expect(key.looked(answers: press, isOnScreen: true, at: after(5.8)) == [.type(press)])
        #expect(key.phase == .idle)
        #expect(key.remark == nil)
        #expect(key.tick(isOnScreen: true, at: after(6)).isEmpty)
    }

    @Test("all being well there is no line under the button at any point")
    func nothingSaidWhenAllIsWell() {
        var key = ready()
        _ = key.pressed(at: noon, press: press)
        #expect(key.remark == nil)
        _ = key.appSaid(app(.listening, for: press), age: 0, at: after(0.2))
        #expect(key.remark == nil)
        _ = key.pressed(at: after(5))
        #expect(key.remark == nil)
        _ = key.appSaid(app(.idle), age: 0, at: after(5.8))
        _ = key.looked(answers: press, isOnScreen: true, at: after(5.8))
        #expect(key.remark == nil)
    }

    // MARK: - The app not standing by

    @Test("with the app not standing by the line says so, before any press")
    func notStandingBy() {
        var key = KeyDictation()
        #expect(key.remark == .notStandingBy)
        #expect(key.face == .notReady)
        _ = key.appSaid(app(.idle, standing: false), age: 0.1, at: noon)
        #expect(key.remark == .notStandingBy)
    }

    @Test("where no trip may be made a press asks nothing of anybody: no app, no microphone")
    func pressOpensNothing() {
        var key = KeyDictation()
        #expect(key.pressed(at: noon, press: press).isEmpty)
        #expect(key.phase == .idle)
        #expect(key.remark == .notStandingBy)
        _ = key.appSaid(app(.idle, standing: false), age: 0.1, at: noon)
        #expect(key.pressed(at: noon, press: press).isEmpty)
    }

    @Test("what the app said too long ago is an app that is not standing by")
    func staleIsNotStanding() {
        var key = ready()
        _ = key.appSaid(app(.idle), age: KeySignal.stale + 0.1, at: noon)
        #expect(!key.appStandsBy)
        #expect(key.pressed(at: noon, press: press).isEmpty)
        _ = key.appSaid(nil, age: 0, at: noon)
        #expect(!key.appStandsBy)
    }

    @Test("the line goes when the app stands by again")
    func lineGoes() {
        var key = KeyDictation()
        _ = key.pressed(at: noon, press: press)
        #expect(key.remark == .notStandingBy)
        _ = key.appSaid(app(.idle), age: 0.1, at: after(4))
        #expect(key.remark == nil)
        #expect(key.face == .ready)
    }

    // MARK: - No answer

    @Test("no word from the app in two seconds: the start is withdrawn and the line says so")
    func noAnswer() {
        var key = ready()
        _ = key.pressed(at: noon, press: press)
        #expect(key.tick(isOnScreen: true, at: after(1)) == [.sayThere])
        #expect(key.tick(isOnScreen: true, at: after(2)) == [.sayThere])
        #expect(key.tick(isOnScreen: true, at: after(2.5)) == [.ask(.cancel, press)])
        #expect(key.phase == .idle)
        #expect(key.remark == .noAnswer)
        #expect(key.face == .ready)
    }

    @Test("an app that says it is opening the microphone has answered, however slow the microphone")
    func slowMicrophone() {
        var key = ready()
        _ = key.pressed(at: noon, press: press)
        for half in 1...12 {
            let moment = after(Double(half) / 2)
            #expect(key.appSaid(app(.opening, for: press), age: 0, at: moment).isEmpty)
            #expect(key.tick(isOnScreen: true, at: moment) == [.sayThere])
        }
        // And one that stops saying so has not.
        #expect(key.tick(isOnScreen: true, at: after(8.5)) == [.ask(.cancel, press)])
        #expect(key.remark == .noAnswer)
    }

    @Test("what the app says of another press, or of its own button, is not an answer")
    func notAnAnswer() {
        var key = ready()
        _ = key.pressed(at: noon, press: press)
        _ = key.appSaid(app(.listening, for: UUID()), age: 0, at: after(0.2))
        #expect(key.phase == .asking(press, since: noon))
        _ = key.appSaid(app(.listening), age: 0, at: after(0.4))
        #expect(key.phase == .asking(press, since: noon))
        _ = key.appSaid(app(.refused, for: UUID()), age: 0, at: after(0.6))
        #expect(key.phase == .asking(press, since: noon))
    }

    @Test("the app could not open the microphone: the line says so, the key is a microphone again")
    func refused() {
        var key = ready()
        _ = key.pressed(at: noon, press: press)
        #expect(key.appSaid(app(.refused, for: press), age: 0, at: after(0.3)).isEmpty)
        #expect(key.phase == .idle)
        #expect(key.remark == .refused)
        #expect(key.face == .ready)
    }

    // MARK: - While the app listens

    @Test("an app that goes quiet while listening is told to stop, and nothing is typed")
    func appWentQuiet() {
        var key = listening()
        #expect(key.appSaid(app(.listening, for: press), age: 1, at: after(3)).isEmpty)
        #expect(
            key.appSaid(app(.listening, for: press), age: KeySignal.stale + 0.5, at: after(6))
                == [.ask(.cancel, press)])
        #expect(key.phase == .idle)
        #expect(key.remark == .appWentQuiet)
        // If its sentence comes all the same it is not this keyboard's to type.
        #expect(key.looked(answers: press, isOnScreen: true, at: after(7)).isEmpty)
    }

    @Test("a recording the app ended by itself still has its sentence typed")
    func endedByTheApp() {
        var key = listening()
        #expect(key.appSaid(app(.recognising, for: press), age: 0, at: after(120)).isEmpty)
        #expect(key.phase == .awaiting(press, until: after(126)))
        #expect(key.face == .busy)
        _ = key.appSaid(app(.idle), age: 0, at: after(122))
        #expect(key.looked(answers: press, isOnScreen: true, at: after(122)) == [.type(press)])
    }

    @Test("the app idle again before it was seen to recognise: the sentence is still looked for")
    func endedAndIdleAlready() {
        var key = listening()
        #expect(key.appSaid(app(.idle), age: 0, at: after(40)).isEmpty)
        #expect(key.phase == .awaiting(press, until: after(46)))
        #expect(key.looked(answers: press, isOnScreen: true, at: after(40)) == [.type(press)])
    }

    @Test("a press while the app is still being asked ends it like any other")
    func pressWhileAsking() {
        var key = ready()
        _ = key.pressed(at: noon, press: press)
        #expect(key.pressed(at: after(0.3)) == [.ask(.stop, press)])
        #expect(key.phase == .awaiting(press, until: after(6.3)))
    }

    // MARK: - The sentence

    @Test("a press while a sentence is on its way does nothing")
    func pressWhileAwaiting() {
        var key = awaiting()
        #expect(key.face == .busy)
        #expect(key.pressed(at: after(6), press: UUID()).isEmpty)
        #expect(key.phase == .awaiting(press, until: after(11)))
    }

    @Test("the app idle and nothing waiting: nothing was heard, and the wait is over")
    func noSentence() {
        var key = awaiting()
        _ = key.appSaid(app(.idle), age: 0, at: after(5.6))
        #expect(key.looked(answers: nil, isOnScreen: true, at: after(5.6)).isEmpty)
        #expect(key.phase == .idle)
        #expect(key.remark == .noSentence)
    }

    @Test("idle said before the stop was pressed is not taken for the end of this sentence")
    func idleFromBefore() {
        var key = ready()
        _ = key.pressed(at: noon, press: press)
        // Pressed again before the app said anything of this press.
        _ = key.pressed(at: after(0.3))
        #expect(key.looked(answers: nil, isOnScreen: true, at: after(0.3)).isEmpty)
        #expect(key.phase == .awaiting(press, until: after(6.3)))
    }

    @Test("a sentence that answers another press, or none, is not touched")
    func notMine() {
        var key = awaiting()
        _ = key.appSaid(app(.recognising, for: press), age: 0, at: after(5.5))
        #expect(key.looked(answers: UUID(), isOnScreen: true, at: after(5.5)).isEmpty)
        #expect(key.looked(answers: nil, isOnScreen: true, at: after(5.6)).isEmpty)
        #expect(key.phase == .awaiting(press, until: after(11)))

        // A keyboard that asked for nothing expects nothing.
        var idle = ready()
        #expect(idle.looked(answers: press, isOnScreen: true, at: noon).isEmpty)
        var asking = ready()
        _ = asking.pressed(at: noon, press: press)
        #expect(asking.looked(answers: press, isOnScreen: true, at: noon).isEmpty)
        var hearing = listening()
        #expect(hearing.looked(answers: press, isOnScreen: true, at: after(1)).isEmpty)
    }

    @Test("a keyboard that is not on the screen types nothing")
    func offScreen() {
        var key = awaiting()
        _ = key.appSaid(app(.idle), age: 0, at: after(5.8))
        #expect(key.looked(answers: press, isOnScreen: false, at: after(5.8)).isEmpty)
        #expect(key.phase == .awaiting(press, until: after(11)))
        // On the screen again in time, it is typed.
        #expect(key.looked(answers: press, isOnScreen: true, at: after(6.2)) == [.type(press)])
    }

    @Test("its own sentence come too late is removed and typed nowhere, on the screen or off it")
    func cameTooLate() {
        for onScreen in [true, false] {
            var key = awaiting()
            _ = key.appSaid(app(.recognising, for: press), age: 0, at: after(11.1))
            #expect(key.looked(answers: press, isOnScreen: onScreen, at: after(11.1)) == [.remove])
            #expect(key.phase == .idle)
            #expect(key.remark == .cameTooLate)
        }
    }

    @Test("six seconds with no sentence: the line says so, and one that comes later is removed")
    func notInTime() {
        #expect(KeyDictation.longestSentence == 6)
        var key = awaiting()
        _ = key.appSaid(app(.recognising, for: press), age: 0, at: after(10.9))
        #expect(key.looked(answers: nil, isOnScreen: true, at: after(10.9)).isEmpty)
        #expect(key.phase == .awaiting(press, until: after(11)))
        #expect(key.looked(answers: nil, isOnScreen: true, at: after(11.2)).isEmpty)
        #expect(key.phase == .gaveUp(press))
        #expect(key.remark == .notInTime)
        #expect(key.tick(isOnScreen: true, at: after(11.5)).isEmpty)

        #expect(key.looked(answers: press, isOnScreen: true, at: after(14)) == [.remove])
        #expect(key.phase == .idle)
        #expect(key.remark == .cameTooLate)
    }

    @Test("a sentence that could not be taken was not typed, and the line says which way")
    func couldNotType() {
        var key = awaiting()
        _ = key.appSaid(app(.idle), age: 0, at: after(5.8))
        #expect(key.looked(answers: press, isOnScreen: true, at: after(5.8)) == [.type(press)])
        key.couldNotType(isStuck: true)
        #expect(key.remark == .couldNotType)
        key.couldNotType(isStuck: false)
        #expect(key.remark == .noSentence)
    }

    // MARK: - Leaving the field

    @Test("the keyboard gone while the app listens: the recording is cancelled")
    func leftWhileListening() {
        var key = listening()
        #expect(key.leftTheField() == [.ask(.cancel, press)])
        #expect(key.phase == .gaveUp(press))
        #expect(key.tick(isOnScreen: true, at: after(3)).isEmpty)
        // Whatever comes of it is removed and not typed, and nothing is said of it.
        #expect(key.looked(answers: press, isOnScreen: true, at: after(4)) == [.remove])
        #expect(key.phase == .idle)
        #expect(key.remark == nil)
    }

    @Test("the keyboard gone while the app is being asked: the start is withdrawn")
    func leftWhileAsking() {
        var key = ready()
        _ = key.pressed(at: noon, press: press)
        #expect(key.leftTheField() == [.ask(.cancel, press)])
        #expect(key.phase == .gaveUp(press))
    }

    @Test("the keyboard gone while its sentence is on its way: the app is told to keep it")
    func leftWhileAwaiting() {
        var key = awaiting()
        #expect(key.leftTheField() == [.ask(.cancel, press)])
        #expect(key.phase == .gaveUp(press))
        #expect(key.looked(answers: press, isOnScreen: true, at: after(5.5)) == [.remove])
    }

    @Test("a keyboard found to be in no window has left the field")
    func foundOffScreen() {
        var key = listening()
        #expect(key.tick(isOnScreen: false, at: after(2)) == [.ask(.cancel, press)])
        #expect(key.phase == .gaveUp(press))
        var idle = ready()
        #expect(idle.tick(isOnScreen: false, at: after(2)).isEmpty)
        #expect(idle.leftTheField().isEmpty)
    }

    @Test("after leaving, a new press begins a new sentence with a new identifier")
    func pressAfterLeaving() {
        var key = listening()
        _ = key.leftTheField()
        let second = UUID()
        _ = key.appSaid(app(.idle), age: 0.1, at: after(20))
        #expect(key.pressed(at: after(20), press: second) == [.sayThere, .ask(.start, second)])
        #expect(key.phase == .asking(second, since: after(20)))
        // The sentence of the press before is no longer this keyboard's concern.
        #expect(key.looked(answers: press, isOnScreen: true, at: after(20)).isEmpty)
    }

    @Test("the keyboard opens the file a sentence waits in only when one of its own may be there")
    func looksForSentence() {
        var key = ready()
        #expect(!key.looksForSentence)
        _ = key.pressed(at: noon, press: press)
        #expect(!key.looksForSentence)
        _ = key.appSaid(app(.listening, for: press), age: 0, at: after(0.2))
        #expect(!key.looksForSentence)
        _ = key.pressed(at: after(5))
        #expect(key.looksForSentence)
        _ = key.leftTheField()
        #expect(key.looksForSentence)
        _ = key.looked(answers: press, isOnScreen: true, at: after(6))
        #expect(!key.looksForSentence)
    }

    // MARK: - Saying it is there

    @Test("the keyboard says it is there while it asks, is listened for or waits; not otherwise")
    func saysItIsThere() {
        var key = ready()
        #expect(!key.saysItIsThere)
        _ = key.pressed(at: noon, press: press)
        #expect(key.saysItIsThere)
        _ = key.appSaid(app(.listening, for: press), age: 0, at: after(0.2))
        #expect(key.saysItIsThere)
        _ = key.pressed(at: after(5))
        #expect(key.saysItIsThere)
        _ = key.leftTheField()
        #expect(!key.saysItIsThere)
    }

    // MARK: - A sentence the app says may take longer

    /// What the app says while it recognises, with how long the sentence may take.
    private func recognising(mayTake: TimeInterval?, for press: UUID? = nil) -> StandbyState {
        StandbyState(
            date: noon, standing: true, doing: .recognising, press: press, mayTake: mayTake)
    }

    @Test("the app says its sentence may take longer, and the keyboard waits that long")
    func waitsLonger() {
        var key = awaiting(stopped: 5)
        let said = recognising(mayTake: 14, for: press)
        #expect(key.appSaid(said, age: 0, at: after(5.5)).isEmpty)
        // From when the recording ended, not from when the app said so.
        #expect(key.phase == .awaiting(press, until: after(19)))
        #expect(key.looked(answers: nil, isOnScreen: true, at: after(12)).isEmpty)
        #expect(key.remark == nil)
        #expect(key.looked(answers: press, isOnScreen: true, at: after(18)) == [.type(press)])
        #expect(key.phase == .idle)
    }

    @Test("a sentence that comes after the longer wait is removed, not typed")
    func longerWaitEnds() {
        var key = awaiting(stopped: 5)
        _ = key.appSaid(recognising(mayTake: 10, for: press), age: 0, at: after(5.5))
        #expect(key.looked(answers: press, isOnScreen: true, at: after(15.5)) == [.remove])
        #expect(key.remark == .cameTooLate)
    }

    @Test(
        "it never waits past half a minute, whatever the app says",
        arguments: [31.0, 500, 1e12, .greatestFiniteMagnitude])
    func waitIsCapped(mayTake: TimeInterval) {
        var key = awaiting(stopped: 5)
        _ = key.appSaid(recognising(mayTake: mayTake, for: press), age: 0, at: after(5.5))
        #expect(key.phase == .awaiting(press, until: after(5 + KeyDictation.longestWait)))
    }

    @Test(
        "a time that is shorter, or no time at all, leaves the six seconds as they are",
        arguments: [nil, 0, 2, 6, -40, .infinity, -.infinity, .nan] as [TimeInterval?])
    func waitIsNeverShortened(mayTake: TimeInterval?) {
        var key = awaiting(stopped: 5)
        _ = key.appSaid(recognising(mayTake: mayTake, for: press), age: 0, at: after(5.5))
        #expect(key.phase == .awaiting(press, until: after(11)))
    }

    @Test("said of another press, or of none, it is not believed")
    func waitIsItsOwn() {
        var key = awaiting(stopped: 5)
        _ = key.appSaid(recognising(mayTake: 20, for: UUID()), age: 0, at: after(5.5))
        _ = key.appSaid(recognising(mayTake: 20, for: nil), age: 0, at: after(6))
        #expect(key.phase == .awaiting(press, until: after(11)))
    }

    @Test("said too long ago, or while the app is not recognising, it is not believed")
    func waitIsFreshAndOfASentence() {
        var key = awaiting(stopped: 5)
        _ = key.appSaid(recognising(mayTake: 20, for: press), age: 3, at: after(5.5))
        let idle = StandbyState(
            date: noon, standing: true, doing: .listening, press: press, mayTake: 20)
        _ = key.appSaid(idle, age: 0, at: after(6))
        #expect(key.phase == .awaiting(press, until: after(11)))
    }

    @Test("a wait that was given up is not brought back by it")
    func waitIsNotRevived() {
        var key = awaiting(stopped: 5)
        #expect(key.looked(answers: nil, isOnScreen: true, at: after(11.5)).isEmpty)
        #expect(key.phase == .gaveUp(press))
        _ = key.appSaid(recognising(mayTake: 20, for: press), age: 0, at: after(12))
        #expect(key.phase == .gaveUp(press))
        #expect(key.looked(answers: press, isOnScreen: true, at: after(13)) == [.remove])
        #expect(key.remark == .cameTooLate)
    }

    @Test("a recording the app ended is waited for from when the keyboard heard of it")
    func waitAfterTheAppEnded() {
        var key = listening()
        let said = recognising(mayTake: 13.5, for: press)
        #expect(key.appSaid(said, age: 0, at: after(120)).isEmpty)
        #expect(key.phase == .awaiting(press, until: after(133.5)))
        // And begun and ended before the keyboard had heard that it was listening.
        var early = ready()
        _ = early.pressed(at: noon, press: press)
        #expect(early.appSaid(said, age: 0, at: after(1)).isEmpty)
        #expect(early.phase == .awaiting(press, until: after(14.5)))
    }

    @Test("said again and again, the wait is the longest said, from the same moment")
    func waitSaidTwice() {
        var key = awaiting(stopped: 5)
        _ = key.appSaid(recognising(mayTake: 9, for: press), age: 0, at: after(5.5))
        _ = key.appSaid(recognising(mayTake: 9, for: press), age: 0, at: after(8))
        #expect(key.phase == .awaiting(press, until: after(14)))
        _ = key.appSaid(recognising(mayTake: 7, for: press), age: 0, at: after(9))
        #expect(key.phase == .awaiting(press, until: after(14)))
    }

    // MARK: - The button's face, and its clock

    @Test("the button is red only while the app says it is listening for this press")
    func redOnlyWhileListening() {
        var key = ready()
        _ = key.pressed(at: noon, press: press)
        // Pressed, and the microphone is not open yet.
        #expect(key.face == .busy)
        _ = key.appSaid(app(.opening, for: press), age: 0, at: after(0.05))
        #expect(key.face == .busy)
        // Listening for another keyboard's press, or for the app's own button.
        _ = key.appSaid(app(.listening, for: UUID()), age: 0, at: after(0.1))
        #expect(key.face == .busy)
        _ = key.appSaid(app(.listening), age: 0, at: after(0.15))
        #expect(key.face == .busy)
        _ = key.appSaid(app(.listening, for: press), age: 0, at: after(0.2))
        #expect(key.face == .listening)
        _ = key.pressed(at: after(5))
        #expect(key.face == .busy)
        _ = key.appSaid(app(.idle), age: 0, at: after(5.8))
        _ = key.looked(answers: press, isOnScreen: true, at: after(5.8))
        #expect(key.face == .ready)
    }

    @Test("a keyboard that gave a sentence up shows what a press would do now")
    func faceAfterGivingUp() {
        var key = awaiting(stopped: 5)
        _ = key.looked(answers: nil, isOnScreen: true, at: after(12))
        #expect(key.phase == .gaveUp(press))
        #expect(key.face == .ready)
        _ = key.appSaid(app(.idle, standing: false), age: 0, at: after(13))
        #expect(key.face == .notReady)
    }

    @Test("the clock counts from when the keyboard saw the app listening, and not from the press")
    func clockBegins() {
        var key = ready()
        #expect(key.listeningSince == nil)
        _ = key.pressed(at: noon, press: press)
        _ = key.appSaid(app(.opening, for: press), age: 0, at: after(0.05))
        #expect(key.listeningSince == nil)
        _ = key.appSaid(app(.listening, for: press), age: 0, at: after(0.2))
        #expect(key.listeningSince == after(0.2))
        // Said again twice a second, it does not begin again.
        _ = key.appSaid(app(.listening, for: press), age: 0, at: after(0.7))
        _ = key.tick(isOnScreen: true, at: after(1))
        #expect(key.listeningSince == after(0.2))
    }

    @Test("there is no clock once the recording is over, however it ended")
    func clockEnds() {
        var pressed = listening()
        _ = pressed.pressed(at: after(5))
        #expect(pressed.listeningSince == nil)

        var endedByTheApp = listening()
        _ = endedByTheApp.appSaid(app(.recognising, for: press), age: 0, at: after(120))
        #expect(endedByTheApp.listeningSince == nil)

        var quiet = listening()
        _ = quiet.appSaid(nil, age: 0, at: after(6))
        #expect(quiet.listeningSince == nil)

        var left = listening()
        _ = left.leftTheField()
        #expect(left.listeningSince == nil)

        var refused = listening()
        _ = refused.appSaid(app(.refused, for: press), age: 0, at: after(1))
        #expect(refused.listeningSince == nil)
    }

    @Test("a second recording has a clock of its own")
    func clockOfTheNext() {
        var key = listening()
        _ = key.pressed(at: after(5))
        _ = key.appSaid(app(.idle), age: 0, at: after(5.8))
        _ = key.looked(answers: press, isOnScreen: true, at: after(5.8))
        let second = UUID()
        _ = key.pressed(at: after(20), press: second)
        #expect(key.listeningSince == nil)
        _ = key.appSaid(app(.listening, for: second), age: 0, at: after(20.3))
        #expect(key.listeningSince == after(20.3))
    }
}
