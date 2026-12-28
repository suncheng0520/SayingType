import Foundation
import Testing

@testable import SayingTypePhone

@Suite("What the keyboard's key asks of the app, across the folder the two share")
struct KeySignalTests {

    /// A folder of this test's own, removed when it ends.
    private final class Scratch {
        let directory: URL
        init() {
            directory = FileManager.default.temporaryDirectory
                .appendingPathComponent("key-\(UUID().uuidString)", isDirectory: true)
        }
        deinit { try? FileManager.default.removeItem(at: directory) }
    }

    private let scratch = Scratch()
    private var signal: KeySignal { KeySignal(directory: scratch.directory) }
    private let press = UUID()
    // Not a whole second, so that a date cut short would be found out.
    private let noon = Date(timeIntervalSinceReferenceDate: 800_000_000.1234567)

    @Test("a request is taken once: it is gone from the folder before it is acted on")
    func takenOnce() throws {
        let asked = try signal.ask(.start, id: press, at: noon)
        #expect(asked == KeyRequest(id: press, date: noon, what: .start))
        guard case .request(let taken, let age) = signal.take(at: noon.addingTimeInterval(0.25))
        else {
            Issue.record("the request was not there to take")
            return
        }
        #expect(taken == asked)
        #expect(abs(age - 0.25) < 0.001)
        #expect(!FileManager.default.fileExists(atPath: signal.requestFile.path))
        #expect(signal.take(at: noon) == .nothing)
    }

    @Test("a request takes the place of the one before it: a stop is never queued behind a start")
    func replaces() throws {
        try signal.ask(.start, id: press, at: noon)
        try signal.ask(.stop, id: press, at: noon.addingTimeInterval(4))
        guard case .request(let taken, _) = signal.take(at: noon.addingTimeInterval(4)) else {
            Issue.record("the request was not there to take")
            return
        }
        #expect(taken.what == .stop)
        #expect(signal.take(at: noon) == .nothing)
    }

    @Test("taking says how old a request is and does not judge it: a stop of any age is a stop")
    func ageIsReported() throws {
        try signal.ask(.stop, id: press, at: noon)
        guard case .request(let taken, let age) = signal.take(at: noon.addingTimeInterval(900))
        else {
            Issue.record("an old request was thrown away by the folder")
            return
        }
        #expect(taken.what == .stop)
        #expect(abs(age - 900) < 0.001)
    }

    @Test("a request that cannot be removed is not handed over, so it is not acted on twice")
    func stuck() throws {
        try signal.ask(.start, id: press, at: noon)
        let manager = FileManager.default
        try manager.setAttributes([.posixPermissions: 0o500], ofItemAtPath: scratch.directory.path)
        defer {
            try? manager.setAttributes(
                [.posixPermissions: 0o700], ofItemAtPath: scratch.directory.path)
        }
        #expect(signal.take(at: noon) == .stuck)
        #expect(signal.take(at: noon) == .stuck)
    }

    @Test("no folder, no file, and a file that is not a request all read as nothing")
    func missingAndBroken() throws {
        #expect(signal.take(at: noon) == .nothing)
        #expect(signal.state(at: noon) == nil)
        #expect(signal.thereAge(at: noon) == nil)

        try FileManager.default.createDirectory(
            at: scratch.directory, withIntermediateDirectories: true)
        try Data("{\"what\": ".utf8).write(to: signal.requestFile)
        try Data("soon".utf8).write(to: signal.thereFile)
        try Data("[]".utf8).write(to: signal.stateFile)
        #expect(signal.take(at: noon) == .nothing)
        // And it is cleared away, so that it is not read at every look.
        #expect(!FileManager.default.fileExists(atPath: signal.requestFile.path))
        #expect(signal.thereAge(at: noon) == nil)
        #expect(signal.state(at: noon) == nil)
    }

    @Test("a request for something this build does not know is nothing, and is removed")
    func unknownRequest() throws {
        try FileManager.default.createDirectory(
            at: scratch.directory, withIntermediateDirectories: true)
        let other = "{\"id\":\"\(press.uuidString)\",\"date\":0,\"what\":\"open-the-app\"}"
        try Data(other.utf8).write(to: signal.requestFile)
        #expect(signal.take(at: noon) == .nothing)
        #expect(!FileManager.default.fileExists(atPath: signal.requestFile.path))
    }

    @Test("the keyboard says it is there, and the app reads how long ago")
    func there() {
        signal.sayThere(at: noon)
        #expect(abs((signal.thereAge(at: noon.addingTimeInterval(1.5)) ?? 99) - 1.5) < 0.001)
        signal.sayThere(at: noon.addingTimeInterval(2))
        #expect(abs((signal.thereAge(at: noon.addingTimeInterval(2.5)) ?? 99) - 0.5) < 0.001)
    }

    @Test("what the app says of itself is read back whole, with how long ago it was said")
    func state() throws {
        let said = StandbyState(date: noon, standing: true, doing: .listening, press: press)
        signal.say(said)
        let read = try #require(signal.state(at: noon.addingTimeInterval(0.75)))
        #expect(read.state == said)
        #expect(abs(read.age - 0.75) < 0.001)

        signal.say(StandbyState(date: noon, standing: false, doing: .idle))
        #expect(signal.state(at: noon)?.state.press == nil)
    }

    @Test("how long a sentence may take is read back with the rest, and is nothing when not said")
    func stateWithItsTime() throws {
        let said = StandbyState(
            date: noon, standing: true, doing: .recognising, press: press, mayTake: 13.5)
        signal.say(said)
        #expect(try #require(signal.state(at: noon)).state == said)

        signal.say(StandbyState(date: noon, standing: true, doing: .recognising, press: press))
        #expect(try #require(signal.state(at: noon)).state.mayTake == nil)
        // An app that says nothing of it writes no such key, so a file is as it was
        // before there was one.
        let written = try String(contentsOf: signal.stateFile, encoding: .utf8)
        #expect(!written.contains("mayTake"))
    }

    @Test("what the app said is believed for two and a half seconds, and never from ahead")
    func staleness() {
        #expect(StandbyState.isFresh(0))
        #expect(StandbyState.isFresh(KeySignal.stale))
        #expect(!StandbyState.isFresh(KeySignal.stale + 0.1))
        #expect(!StandbyState.isFresh(-5))
    }

    @Test("an app that starts clears what was asked of one that was not running")
    func clear() throws {
        try signal.ask(.start, id: press, at: noon)
        signal.sayThere(at: noon)
        signal.say(StandbyState(date: noon, standing: true, doing: .idle))
        signal.clear()
        #expect(signal.take(at: noon) == .nothing)
        #expect(signal.thereAge(at: noon) == nil)
        #expect(signal.state(at: noon) == nil)
    }

    @Test("none of the three files holds anything but identifiers, dates and names of states")
    func noWords() throws {
        try signal.ask(.start, id: press, at: noon)
        signal.sayThere(at: noon)
        signal.say(StandbyState(date: noon, standing: true, doing: .recognising, press: press))
        let names = try FileManager.default.contentsOfDirectory(atPath: scratch.directory.path)
        #expect(Set(names) == ["key-request.json", "key-there", "standby-state.json"])
        let request = try JSONSerialization.jsonObject(with: Data(contentsOf: signal.requestFile))
        #expect(Set(((request as? [String: Any]) ?? [:]).keys) == ["id", "date", "what"])
        let state = try JSONSerialization.jsonObject(with: Data(contentsOf: signal.stateFile))
        #expect(
            Set(((state as? [String: Any]) ?? [:]).keys) == ["date", "standing", "doing", "press"])
    }

    // MARK: - A trip

    @Test("a request for a trip carries the number of the app the keyboard is in, and no name")
    func tripRequest() throws {
        let asked = try signal.ask(.trip, id: press, host: 4127, at: noon)
        #expect(asked.host == 4127)
        let written = try JSONSerialization.jsonObject(with: Data(contentsOf: signal.requestFile))
        let fields = try #require(written as? [String: Any])
        #expect(Set(fields.keys) == ["id", "date", "what", "host"])
        #expect(fields["what"] as? String == "trip")
        #expect(fields["host"] as? Int == 4127)
        guard case .request(let taken, let age) = signal.take(at: noon.addingTimeInterval(0.3))
        else {
            Issue.record("the request was not handed over")
            return
        }
        #expect(taken == asked)
        #expect(abs(age - 0.3) < 0.001)
    }

    @Test("a keyboard that cannot say which app it is in leaves the number out")
    func tripRequestWithoutHost() throws {
        try signal.ask(.trip, id: press, at: noon)
        let written = try JSONSerialization.jsonObject(with: Data(contentsOf: signal.requestFile))
        #expect(Set(((written as? [String: Any]) ?? [:]).keys) == ["id", "date", "what"])
        guard case .request(let taken, _) = signal.take(at: noon) else {
            Issue.record("the request was not handed over")
            return
        }
        #expect(taken.what == .trip)
        #expect(taken.host == nil)
    }

    @Test("the keyboard says which press it is there for")
    func thereForAPress() throws {
        signal.sayThere(for: press, at: noon)
        let read = try #require(signal.there(at: noon.addingTimeInterval(0.5)))
        #expect(read.press == press)
        #expect(abs(read.age - 0.5) < 0.001)
        // How long ago is read as it was before a press was named.
        #expect(abs((signal.thereAge(at: noon.addingTimeInterval(0.5)) ?? 99) - 0.5) < 0.001)

        signal.sayThere(at: noon)
        #expect(try #require(signal.there(at: noon)).press == nil)
    }

    @Test("a word that is not a time is no word, and a press that is not one is no press")
    func thereMisread() throws {
        try FileManager.default.createDirectory(
            at: scratch.directory, withIntermediateDirectories: true)
        try Data("soon".utf8).write(to: signal.thereFile)
        #expect(signal.there(at: noon) == nil)
        try Data("\(noon.timeIntervalSinceReferenceDate)\nnot-a-press".utf8).write(
            to: signal.thereFile)
        let read = try #require(signal.there(at: noon))
        #expect(read.press == nil)
        #expect(abs(read.age) < 0.001)
    }

    @Test("the app says that a recording waits to be taken, from which number, and since when")
    func stateOfATrip() throws {
        let said = StandbyState(
            date: noon, standing: true, doing: .listening, press: press,
            awaits: StandbyState.Awaited(host: 4127, since: noon.addingTimeInterval(-1.5)),
            inFront: false)
        signal.say(said)
        #expect(try #require(signal.state(at: noon)).state == said)
        let written = try JSONSerialization.jsonObject(with: Data(contentsOf: signal.stateFile))
        let fields = try #require(written as? [String: Any])
        #expect(
            Set(fields.keys) == ["date", "standing", "doing", "press", "awaits", "inFront"])
        #expect(Set(((fields["awaits"] as? [String: Any]) ?? [:]).keys) == ["host", "since"])
    }

    @Test("what an app without trips wrote is read as no recording waiting and not in front")
    func stateFromBefore() throws {
        signal.say(StandbyState(date: noon, standing: true, doing: .idle))
        let read = try #require(signal.state(at: noon)).state
        #expect(read.awaits == nil)
        #expect(read.inFront == nil)
        let written = try JSONSerialization.jsonObject(with: Data(contentsOf: signal.stateFile))
        #expect(Set(((written as? [String: Any]) ?? [:]).keys) == ["date", "standing", "doing"])
    }

    @Test("the folder is its owner's alone")
    func permissions() throws {
        try signal.ask(.start, id: press, at: noon)
        let folder = try FileManager.default.attributesOfItem(atPath: scratch.directory.path)
        #expect((folder[.posixPermissions] as? NSNumber)?.intValue == 0o700)
    }

    @Test("the notification is named after the app group, and says only which way to look")
    func names() {
        #expect(KeySignal.name(.request, group: "group.example") == "group.example.key.request")
        #expect(KeySignal.name(.state, group: "group.example") == "group.example.key.state")
    }
}

@Suite("What the app does with what the keyboard asked")
struct KeyAnswerTests {

    private func action(
        _ what: KeyRequest.What, age: TimeInterval = 0.01, phase: PhoneDictation.Phase,
        standing: Bool = true, ready: Bool = true
    ) -> KeyAnswer.Action {
        KeyAnswer.action(
            for: what, age: age, phase: phase, isStandingBy: standing, engineIsReady: ready)
    }

    @Test("a stop is obeyed whenever a recording is in hand: any age, window or no window")
    func stopIsObeyed() {
        for phase in [PhoneDictation.Phase.opening, .listening] {
            for age in [0.01, 2.5, 30, 100_000, -40] {
                for standing in [true, false] {
                    for ready in [true, false] {
                        #expect(
                            action(.stop, age: age, phase: phase, standing: standing, ready: ready)
                                == .finish)
                    }
                }
            }
        }
    }

    @Test("a cancel is obeyed the same way, and its sentence stays in the app")
    func cancelIsObeyed() {
        for phase in [PhoneDictation.Phase.opening, .listening] {
            for age in [0.01, 30, 100_000] {
                #expect(action(.cancel, age: age, phase: phase, standing: false) == .finishKeeping)
            }
        }
    }

    @Test("a cancel after the recording keeps the sentence out of the folder, or takes it out")
    func cancelAfterwards() {
        #expect(action(.cancel, age: 9, phase: .recognising) == .keep)
        #expect(action(.cancel, age: 9, phase: .idle) == .withdraw)
    }

    @Test("a stop with no recording in hand does nothing")
    func stopWithNothing() {
        #expect(action(.stop, phase: .idle) == .nothing(.noRecording))
        #expect(action(.stop, phase: .recognising) == .nothing(.noRecording))
    }

    @Test("a start is acted on when it is fresh, the app idle and ready, and the window up")
    func startBegins() {
        #expect(action(.start, age: 0.005, phase: .idle) == .begin)
        #expect(action(.start, age: KeyAnswer.longestStart, phase: .idle) == .begin)
    }

    @Test("a start more than two seconds old is not acted on, nor one dated ahead")
    func startGoesStale() {
        #expect(KeyAnswer.longestStart == 2)
        #expect(action(.start, age: 2.1, phase: .idle) == .nothing(.tooOld))
        #expect(action(.start, age: 600, phase: .idle) == .nothing(.tooOld))
        #expect(action(.start, age: -5, phase: .idle) == .nothing(.tooOld))
    }

    @Test("a start with the window down opens no microphone")
    func startNeedsTheWindow() {
        #expect(action(.start, phase: .idle, standing: false) == .nothing(.notStandingBy))
    }

    @Test("a start with the recogniser not ready opens no microphone")
    func startNeedsTheEngine() {
        #expect(action(.start, phase: .idle, ready: false) == .nothing(.engineNotReady))
    }

    @Test("a start while a sentence is in hand does not begin another")
    func startWhileBusy() {
        for phase in [PhoneDictation.Phase.opening, .listening, .recognising] {
            #expect(action(.start, phase: phase) == .nothing(.busy))
        }
    }

    // MARK: - A trip

    private func trip(
        age: TimeInterval = 0.3, phase: PhoneDictation.Phase = .idle, standing: Bool = false,
        ready: Bool = true, inFront: Bool = true, ownField: Bool = false
    ) -> KeyAnswer.Action {
        KeyAnswer.action(
            for: .trip, age: age, phase: phase, isStandingBy: standing, engineIsReady: ready,
            isInFront: inFront, fromOwnField: ownField)
    }

    @Test("a trip begins with the app in front, idle and ready: the window is not asked of it")
    func tripBegins() {
        #expect(trip() == .beginTrip)
        #expect(trip(standing: true) == .beginTrip)
        #expect(trip(age: KeyAnswer.longestTrip) == .beginTrip)
    }

    @Test("not in front yet, or the recogniser not ready: it waits, and opens no microphone")
    func tripWaits() {
        #expect(trip(inFront: false) == .wait)
        #expect(trip(ready: false) == .wait)
        #expect(trip(ready: false, inFront: false) == .wait)
    }

    @Test("three seconds is as old as a trip may be: a slow launch ends in the ordinary screen")
    func tripGoesStale() {
        #expect(KeyAnswer.longestTrip == 3)
        #expect(trip(age: 3.1) == .nothing(.tooOld))
        #expect(trip(age: 900) == .nothing(.tooOld))
        #expect(trip(age: -5) == .nothing(.tooOld))
        // Waiting does not keep it young.
        #expect(trip(age: 3.1, inFront: false) == .nothing(.tooOld))
        #expect(trip(age: 3.1, ready: false) == .nothing(.tooOld))
    }

    @Test("a press made in a field of the app's own is refused: there is nowhere to go back to")
    func tripFromOwnField() {
        #expect(trip(ownField: true) == .nothing(.ownField))
        #expect(trip(inFront: false, ownField: true) == .nothing(.ownField))
    }

    @Test("a trip while a sentence is in hand does not begin another")
    func tripWhileBusy() {
        for phase in [PhoneDictation.Phase.opening, .listening, .recognising] {
            #expect(trip(phase: phase) == .nothing(.busy))
            #expect(trip(phase: phase, inFront: false) == .nothing(.busy))
        }
    }

    @Test("what a start and a stop are asked is not changed by where the app is")
    func theRestIsAsItWas() {
        for inFront in [true, false] {
            #expect(
                KeyAnswer.action(
                    for: .start, age: 0.1, phase: .idle, isStandingBy: false,
                    engineIsReady: true, isInFront: inFront) == .nothing(.notStandingBy))
            #expect(
                KeyAnswer.action(
                    for: .stop, age: 0.1, phase: .listening, isStandingBy: false,
                    engineIsReady: true, isInFront: inFront) == .finish)
        }
    }
}

@Suite("Whether a recording the keyboard's key began goes on")
struct KeyWatchTests {

    @Test("it goes on while the keyboard says it is there")
    func goesOn() {
        #expect(KeyWatch.verdict(isRecording: true, thereAge: 0.4) == .goOn)
        #expect(KeyWatch.verdict(isRecording: true, thereAge: KeyWatch.longestUnheld) == .goOn)
    }

    @Test("three seconds with no word from the keyboard ends it, and so does no word ever")
    func silenceEndsIt() {
        #expect(KeyWatch.longestUnheld == 3)
        #expect(KeyWatch.verdict(isRecording: true, thereAge: 3.1) == .endForSilence)
        #expect(KeyWatch.verdict(isRecording: true, thereAge: nil) == .endForSilence)
        // A word dated ahead is a clock that was wrong, not a keyboard that is there.
        #expect(KeyWatch.verdict(isRecording: true, thereAge: -5) == .endForSilence)
    }

    @Test("with no recording in hand there is nothing to watch")
    func over() {
        #expect(KeyWatch.verdict(isRecording: false, thereAge: 0.1) == .over)
        #expect(KeyWatch.verdict(isRecording: false, thereAge: nil) == .over)
    }

    // MARK: - A recording that came by a trip

    private let press = UUID()

    @Test("in front it goes on with no keyboard: the app's own screen shows it")
    func untakenInFront() {
        #expect(KeyWatch.verdict(isRecording: true, untaken: .inFront) == .goOn)
        #expect(KeyWatch.verdict(isRecording: false, untaken: .inFront) == .over)
    }

    @Test("once the app has left the front a keyboard has eight seconds to say it is there, once")
    func untakenAfterLeaving() {
        #expect(KeyWatch.longestUntaken == 8)
        #expect(KeyWatch.verdict(isRecording: true, untaken: .left(0.2)) == .goOn)
        #expect(KeyWatch.verdict(isRecording: true, untaken: .left(8)) == .goOn)
        #expect(KeyWatch.verdict(isRecording: true, untaken: .left(8.1)) == .endForSilence)
        #expect(KeyWatch.verdict(isRecording: true, untaken: .left(600)) == .endForSilence)
        // A leaving dated ahead buys no time.
        #expect(KeyWatch.verdict(isRecording: true, untaken: .left(-5)) == .endForSilence)
        #expect(KeyWatch.verdict(isRecording: false, untaken: .left(1)) == .over)
    }

    @Test("it is taken by a word for its press, said a moment ago and since the app left the front")
    func taken() {
        #expect(KeyWatch.takes(KeySignal.There(age: 0.2, press: press), press: press, leftAgo: 1))
        #expect(KeyWatch.takes(KeySignal.There(age: 1, press: press), press: press, leftAgo: 1))
        #expect(KeyWatch.takes(KeySignal.There(age: 2.9, press: press), press: press, leftAgo: 7))
    }

    @Test("not by a word for another press or for none, nor by an old one, nor by none")
    func notTaken() {
        func takes(_ age: TimeInterval, for said: UUID?, leftAgo: TimeInterval) -> Bool {
            KeyWatch.takes(KeySignal.There(age: age, press: said), press: press, leftAgo: leftAgo)
        }
        #expect(!takes(0.2, for: UUID(), leftAgo: 1))
        #expect(!takes(0.2, for: nil, leftAgo: 1))
        #expect(!takes(3.1, for: press, leftAgo: 7))
        #expect(!takes(-5, for: press, leftAgo: 7))
        #expect(!KeyWatch.takes(nil, press: press, leftAgo: 1))
    }

    @Test("what a keyboard said before the app left the front, it said from the field it covered")
    func saidBeforeLeaving() {
        let before = KeySignal.There(age: 1.5, press: press)
        #expect(!KeyWatch.takes(before, press: press, leftAgo: 1))
        // And while the app is in front nothing is taken.
        let now = KeySignal.There(age: 0.1, press: press)
        #expect(!KeyWatch.takes(now, press: press, leftAgo: nil))
    }
}

@Suite("When the app stops standing by, by itself")
struct StandingByTests {

    @Test("ten minutes with no sentence, and the window goes")
    func endsItself() {
        #expect(StandingBy.longestIdle == 600)
        #expect(!StandingBy.endsItself(idle: 599, sentenceInHand: false))
        #expect(StandingBy.endsItself(idle: 600, sentenceInHand: false))
        #expect(StandingBy.endsItself(idle: 4000, sentenceInHand: false))
    }

    @Test("never in the middle of a sentence")
    func notDuringASentence() {
        #expect(!StandingBy.endsItself(idle: 4000, sentenceInHand: true))
    }

    @Test("in front the window is asked the ordinary way, however often it has been asked")
    func inFrontNothingChanges() {
        for asked in [0, 1, 2, 60, 4000] {
            #expect(StandingBy.asking(inFront: true, askedBefore: asked) == .stop)
        }
    }

    @Test("behind another app it is asked the ordinary way once, then its picture is taken away")
    func behindAnotherApp() {
        #expect(StandingBy.asking(inFront: false, askedBefore: 0) == .stop)
        for asked in [1, 2, 60, 4000] {
            #expect(StandingBy.asking(inFront: false, askedBefore: asked) == .withdrawPicture)
        }
    }

    @Test("a window asked in front that stays is not given the other way until the app is behind")
    func askedInFrontThenLeft() {
        #expect(StandingBy.asking(inFront: true, askedBefore: 3) == .stop)
        #expect(StandingBy.asking(inFront: false, askedBefore: 3) == .withdrawPicture)
    }
}
