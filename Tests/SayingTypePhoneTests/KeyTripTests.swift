import Foundation
import Testing

@testable import SayingTypePhone

@Suite("The keyboard's side of a trip: it opens the app, and the keyboard that comes up takes over")
struct KeyTripTests {

    typealias Effect = KeyDictation.Effect

    private let press = UUID()
    private let noon = Date(timeIntervalSinceReferenceDate: 800_000_000)

    private func after(_ seconds: TimeInterval) -> Date { noon.addingTimeInterval(seconds) }

    /// A keyboard with Full Access, in some other app, that has heard nothing of the app.
    private func key() -> KeyDictation {
        var key = KeyDictation()
        key.field(allowsTrip: true)
        return key
    }

    /// What the app says of itself.
    private func app(
        _ doing: StandbyState.Doing, for press: UUID? = nil, standing: Bool = false,
        awaits: StandbyState.Awaited? = nil, inFront: Bool = false
    ) -> StandbyState {
        StandbyState(
            date: noon, standing: standing, doing: doing, press: press, awaits: awaits,
            inFront: inFront)
    }

    /// The app behind another app, its window up, listening for a trip's press that no
    /// keyboard has taken.
    private func waiting(host: Int32? = 41, since: Date? = nil, inFront: Bool = false)
        -> StandbyState
    {
        app(
            .listening, for: press, standing: true,
            awaits: StandbyState.Awaited(host: host, since: since ?? noon),
            inFront: inFront)
    }

    /// A keyboard that pressed for a trip at noon.
    private func opening() -> KeyDictation {
        var key = key()
        #expect(key.pressed(at: noon, press: press) == [.ask(.trip, press), .openApp])
        #expect(key.phase == .opening(press, since: noon))
        return key
    }

    // MARK: - The press

    @Test("with the app not running the button is ready, and says nothing")
    func readyForATrip() {
        var key = key()
        #expect(key.wouldTrip)
        #expect(key.face == .ready)
        #expect(key.remark == nil)
        _ = key.appSaid(app(.idle), age: 0.3, at: noon)
        #expect(key.wouldTrip)
        #expect(key.face == .ready)
        #expect(key.remark == nil)
    }

    @Test("the request is left before the app is opened, so that it is there when the app looks")
    func requestFirst() {
        var key = key()
        #expect(key.pressed(at: noon, press: press) == [.ask(.trip, press), .openApp])
        #expect(key.press == press)
        #expect(key.face == .busy)
        #expect(key.remark == nil)
        #expect(!key.wouldTrip)
    }

    @Test("a keyboard about to be covered does not say that it is there")
    func saysNothingWhileOpening() {
        var key = opening()
        #expect(!key.saysItIsThere)
        #expect(!key.looksForSentence)
        #expect(key.tick(isOnScreen: true, at: after(0.5)).isEmpty)
    }

    @Test("a second press while the app is being opened opens nothing more")
    func secondPress() {
        var key = opening()
        #expect(key.pressed(at: after(0.3), press: UUID()).isEmpty)
        #expect(key.phase == .opening(press, since: noon))
    }

    @Test("with the app standing by a press is a start, never a trip")
    func standingByIsNoTrip() {
        var key = key()
        _ = key.appSaid(app(.idle, standing: true), age: 0.1, at: noon)
        #expect(!key.wouldTrip)
        #expect(key.pressed(at: noon, press: press) == [.sayThere, .ask(.start, press)])
    }

    // MARK: - Where no trip is made

    @Test("without Full Access: the app could not be opened, nor told what for")
    func withoutFullAccess() {
        var key = KeyDictation()
        #expect(!key.wouldTrip)
        #expect(key.face == .notReady)
        #expect(key.remark == .notStandingBy)
        #expect(key.pressed(at: noon, press: press).isEmpty)
        #expect(key.phase == .idle)
    }

    @Test("from a field of the app's own: there is nowhere to come back to")
    func ownField() {
        var key = key()
        _ = key.appSaid(app(.idle, inFront: true), age: 0.1, at: noon)
        #expect(!key.wouldTrip)
        #expect(key.face == .notReady)
        #expect(key.remark == .notStandingBy)
        #expect(key.pressed(at: noon, press: press).isEmpty)
        #expect(key.phase == .idle)
        // The app behind another again, and it is a trip like any other.
        _ = key.appSaid(app(.idle), age: 0.1, at: after(3))
        #expect(key.wouldTrip)
        #expect(key.remark == nil)
    }

    @Test(
        "with a sentence still in the app's hands: the button is grey and says why",
        arguments: [StandbyState.Doing.opening, .listening, .recognising])
    func appIsBusy(doing: StandbyState.Doing) {
        var key = key()
        _ = key.appSaid(app(doing, for: UUID()), age: 0.1, at: noon)
        #expect(!key.wouldTrip)
        #expect(key.face == .notReady)
        #expect(key.remark == .appIsBusy)
        #expect(key.pressed(at: noon, press: press).isEmpty)
        #expect(key.phase == .idle)
        #expect(key.remark == .appIsBusy)
        // And it goes when the app is free.
        _ = key.appSaid(app(.idle), age: 0.1, at: after(2))
        #expect(key.remark == nil)
        #expect(key.face == .ready)
    }

    @Test("an app that could not open the microphone last time is not busy")
    func refusedIsNotBusy() {
        var key = key()
        _ = key.appSaid(app(.refused, for: UUID()), age: 0.1, at: noon)
        #expect(key.wouldTrip)
    }

    // MARK: - Leaving, and taking it back

    @Test("the keyboard going away does not cancel a trip: that is what a trip is")
    func leavingIsNoCancel() {
        var left = opening()
        #expect(left.leftTheField().isEmpty)
        #expect(left.phase == .idle)

        var offScreen = opening()
        #expect(offScreen.tick(isOnScreen: false, at: after(0.5)).isEmpty)
        #expect(offScreen.phase == .idle)
    }

    @Test("still on the screen two seconds on, with nothing from the app: the trip is taken back")
    func takenBack() {
        var key = opening()
        _ = key.appSaid(nil, age: 0, at: after(1.9))
        #expect(key.lookedForTrip(isOnScreen: true, host: 41, at: after(1.9)).isEmpty)
        _ = key.appSaid(nil, age: 0, at: after(2.1))
        #expect(
            key.lookedForTrip(isOnScreen: true, host: 41, at: after(2.1))
                == [.ask(.cancel, press)])
        #expect(key.phase == .idle)
        #expect(key.remark == .appDidNotOpen)
        #expect(KeyDictation.longestOpening == 2)
        // And the button is ready to try again.
        #expect(key.face == .ready)
    }

    @Test("the clock alone never takes a trip back: only a look at what the app says does")
    func clockDoesNotTakeBack() {
        var key = opening()
        #expect(key.tick(isOnScreen: true, at: after(30)).isEmpty)
        #expect(key.phase == .opening(press, since: noon))
    }

    @Test("a keyboard that slept through the trip does not end it on waking")
    func sleptThrough() {
        var key = opening()
        // It wakes four seconds on, in the app the person came back to, and reads the
        // app before it judges.
        _ = key.appSaid(waiting(), age: 0.2, at: after(4))
        #expect(key.lookedForTrip(isOnScreen: true, host: 41, at: after(4)) == [.sayThere])
        #expect(key.phase == .listening(press))
        #expect(key.remark == nil)
    }

    @Test("once the app says it has the press, the keyboard that asked keeps nothing of it")
    func appHasIt() {
        var key = opening()
        // The app is in front, and this keyboard has not been told that it is covered.
        _ = key.appSaid(waiting(inFront: true), age: 0.1, at: after(0.4))
        #expect(key.lookedForTrip(isOnScreen: true, host: 41, at: after(0.4)).isEmpty)
        #expect(key.phase == .idle)
        // Nothing is taken back afterwards, however long the app stays in front.
        _ = key.appSaid(waiting(inFront: true), age: 0.1, at: after(20))
        #expect(key.lookedForTrip(isOnScreen: true, host: 41, at: after(20)).isEmpty)
        #expect(key.remark != .appDidNotOpen)
        // Told that it is covered, it has nothing to cancel.
        #expect(key.leftTheField().isEmpty)
    }

    @Test("an app that says it has another press has not come for this one")
    func anotherPress() {
        var key = opening()
        let other = app(
            .listening, for: UUID(), standing: true, awaits: StandbyState.Awaited(host: 99),
            inFront: true)
        _ = key.appSaid(other, age: 0.1, at: after(2.2))
        #expect(
            key.lookedForTrip(isOnScreen: true, host: 41, at: after(2.2))
                == [.ask(.cancel, press)])
        #expect(key.remark == .appDidNotOpen)
    }

    @Test("an app that cannot be opened: the request is taken back at once, and the line says so")
    func couldNotOpen() {
        var key = opening()
        #expect(key.openingFailed() == [.ask(.cancel, press)])
        #expect(key.phase == .idle)
        #expect(key.remark == .appDidNotOpen)
        // Nothing to fail when nothing is being opened.
        #expect(key.openingFailed().isEmpty)
    }

    // MARK: - Taking the recording

    @Test("the keyboard that comes up afterwards takes it: red, the recording's clock, its stop")
    func takes() {
        // Not the one that pressed: a program started when the field came back.
        var key = key()
        _ = key.appSaid(waiting(since: after(-1.2)), age: 0.1, at: noon)
        #expect(key.lookedForTrip(isOnScreen: true, host: 41, at: noon) == [.sayThere])
        #expect(key.phase == .listening(press))
        #expect(key.press == press)
        #expect(key.face == .listening)
        #expect(key.listeningSince == after(-1.2))
        #expect(key.saysItIsThere)
        #expect(key.tick(isOnScreen: true, at: after(1)) == [.sayThere])

        // From here it is this keyboard's own press, as if it had asked.
        #expect(key.pressed(at: after(4)) == [.ask(.stop, press)])
        _ = key.appSaid(
            app(.idle, standing: true), age: 0, at: after(4.8))
        #expect(key.looked(answers: press, isOnScreen: true, at: after(4.8)) == [.type(press)])
    }

    @Test("only from the app the press was made in, when both numbers are known")
    func notFromAnotherApp() {
        var key = key()
        _ = key.appSaid(waiting(host: 41), age: 0.1, at: noon)
        #expect(key.lookedForTrip(isOnScreen: true, host: 77, at: noon).isEmpty)
        #expect(key.phase == .idle)
        // And it does not offer another trip on top of the one under way.
        #expect(!key.wouldTrip)
    }

    @Test("with either number not known, the first keyboard to come up takes it")
    func eitherUnknown() {
        var first = key()
        _ = first.appSaid(waiting(host: nil), age: 0.1, at: noon)
        #expect(first.lookedForTrip(isOnScreen: true, host: 77, at: noon) == [.sayThere])

        var second = key()
        _ = second.appSaid(waiting(host: 41), age: 0.1, at: noon)
        #expect(second.lookedForTrip(isOnScreen: true, host: nil, at: noon) == [.sayThere])
    }

    @Test("the number of the app it is in is read only when a recording waits that names one")
    func numberReadWhenNeeded() {
        final class Count { var reads = 0 }
        let count = Count()
        func number() -> Int32? {
            count.reads += 1
            return 41
        }
        // Up for a minute with nothing waiting, looking twice a second: never read.
        var key = key()
        for half in 0..<120 {
            let now = after(Double(half) / 2)
            _ = key.appSaid(app(.idle, standing: true), age: 0.1, at: now)
            #expect(key.lookedForTrip(isOnScreen: true, host: number(), at: now).isEmpty)
        }
        #expect(count.reads == 0)
        // Nor while the app is still in front, nor by a keyboard off the screen.
        _ = key.appSaid(waiting(inFront: true), age: 0.1, at: after(60))
        _ = key.lookedForTrip(isOnScreen: true, host: number(), at: after(60))
        _ = key.appSaid(waiting(), age: 0.1, at: after(60))
        _ = key.lookedForTrip(isOnScreen: false, host: number(), at: after(60))
        #expect(count.reads == 0)
        // Nor for a recording that says no number: the first keyboard takes it.
        var other = self.key()
        _ = other.appSaid(waiting(host: nil), age: 0.1, at: after(60))
        #expect(other.lookedForTrip(isOnScreen: true, host: number(), at: after(60)) == [.sayThere])
        #expect(count.reads == 0)
        // Once, when it is this keyboard's to take or to leave.
        #expect(key.lookedForTrip(isOnScreen: true, host: number(), at: after(60)) == [.sayThere])
        #expect(count.reads == 1)
        // And not again once it has it.
        _ = key.appSaid(app(.listening, for: press, standing: true), age: 0.1, at: after(61))
        _ = key.lookedForTrip(isOnScreen: true, host: number(), at: after(61))
        #expect(count.reads == 1)
    }

    @Test("not while the app is still the one in front, and not by a keyboard off the screen")
    func notYet() {
        var key = key()
        _ = key.appSaid(waiting(inFront: true), age: 0.1, at: noon)
        #expect(key.lookedForTrip(isOnScreen: true, host: 41, at: noon).isEmpty)
        #expect(key.phase == .idle)

        _ = key.appSaid(waiting(), age: 0.1, at: after(1))
        #expect(key.lookedForTrip(isOnScreen: false, host: 41, at: after(1)).isEmpty)
        #expect(key.phase == .idle)
        #expect(key.lookedForTrip(isOnScreen: true, host: 41, at: after(1.2)) == [.sayThere])
    }

    @Test("a recording that does not wait for a keyboard is nobody's to take")
    func notWaiting() {
        var key = key()
        // Another keyboard's own press, or one already taken: the app says no `awaits`.
        _ = key.appSaid(app(.listening, for: press, standing: true), age: 0.1, at: noon)
        #expect(key.lookedForTrip(isOnScreen: true, host: 41, at: noon).isEmpty)
        // Recognising, or idle, with it: nothing is listening to be taken.
        for doing in [StandbyState.Doing.recognising, .idle, .refused] {
            _ = key.appSaid(
                app(doing, for: press, standing: true, awaits: StandbyState.Awaited(host: 41)),
                age: 0.1, at: noon)
            #expect(key.lookedForTrip(isOnScreen: true, host: 41, at: noon).isEmpty)
        }
        #expect(key.phase == .idle)
    }

    @Test("what the app said too long ago is nothing to take")
    func stale() {
        var key = key()
        _ = key.appSaid(waiting(), age: KeySignal.stale + 0.1, at: noon)
        #expect(key.lookedForTrip(isOnScreen: true, host: 41, at: noon).isEmpty)
        // Taken once, it is not there to take again.
        _ = key.appSaid(waiting(), age: 0.1, at: noon)
        #expect(key.lookedForTrip(isOnScreen: true, host: 41, at: noon) == [.sayThere])
        #expect(key.lookedForTrip(isOnScreen: true, host: 41, at: noon).isEmpty)
    }

    @Test("taken while the microphone is still opening: asked, then red when the app listens")
    func takenWhileOpening() {
        var key = key()
        let stillOpening = app(
            .opening, for: press, standing: true, awaits: StandbyState.Awaited(host: 41))
        _ = key.appSaid(stillOpening, age: 0.1, at: noon)
        #expect(key.lookedForTrip(isOnScreen: true, host: 41, at: noon) == [.sayThere])
        #expect(key.phase == .asking(press, since: noon))
        #expect(key.face == .busy)
        _ = key.appSaid(app(.listening, for: press, standing: true), age: 0, at: after(0.3))
        #expect(key.phase == .listening(press))
        #expect(key.listeningSince == after(0.3))
    }

    @Test("a clock dated ahead is not believed, and one not given begins now")
    func clock() {
        var ahead = key()
        _ = ahead.appSaid(waiting(since: after(50)), age: 0.1, at: noon)
        _ = ahead.lookedForTrip(isOnScreen: true, host: 41, at: noon)
        #expect(ahead.listeningSince == noon)

        var none = key()
        let state = app(
            .listening, for: press, standing: true, awaits: StandbyState.Awaited(host: 41))
        _ = none.appSaid(state, age: 0.1, at: noon)
        _ = none.lookedForTrip(isOnScreen: true, host: 41, at: noon)
        #expect(none.listeningSince == noon)
    }

    @Test("a keyboard with a press of its own in hand takes nothing")
    func busyKeyboard() {
        var key = key()
        _ = key.appSaid(app(.idle, standing: true), age: 0.1, at: noon)
        let own = UUID()
        _ = key.pressed(at: noon, press: own)
        _ = key.appSaid(waiting(), age: 0.1, at: after(0.2))
        #expect(key.lookedForTrip(isOnScreen: true, host: 41, at: after(0.2)).isEmpty)
        #expect(key.phase == .asking(own, since: noon))
    }

    @Test("having taken it, leaving the field cancels it as it does any press")
    func takenThenLeft() {
        var key = key()
        _ = key.appSaid(waiting(), age: 0.1, at: noon)
        _ = key.lookedForTrip(isOnScreen: true, host: 41, at: noon)
        #expect(key.leftTheField() == [.ask(.cancel, press)])
        #expect(key.phase == .gaveUp(press))
    }

    @Test("the keyboard that pressed, covered and come back, takes it like any other")
    func sameKeyboardComesBack() {
        var key = opening()
        #expect(key.leftTheField().isEmpty)
        _ = key.appSaid(waiting(), age: 0.1, at: after(1.3))
        #expect(key.lookedForTrip(isOnScreen: true, host: 41, at: after(1.3)) == [.sayThere])
        #expect(key.phase == .listening(press))
    }
}
