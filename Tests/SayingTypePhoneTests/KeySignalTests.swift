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
}

@Suite("When the app stops standing by, by itself")
struct StandingByTests {

    @Test("five minutes with no sentence, and the window goes")
    func endsItself() {
        #expect(StandingBy.longestIdle == 300)
        #expect(!StandingBy.endsItself(idle: 299, sentenceInHand: false))
        #expect(StandingBy.endsItself(idle: 300, sentenceInHand: false))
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
