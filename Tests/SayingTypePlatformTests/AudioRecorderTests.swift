import Foundation
import Testing

@testable import SayingTypePlatform

/// A microphone that does what the test tells it to.
///
/// The real one needs a device, a permission and an interactive session, and the thing
/// worth testing here needs none of them: what the recorder does when the device it is
/// listening to goes away. That happened to a person before it happened in a test. Their
/// headphones connected as they pressed the key, the system's input changed three times in
/// four seconds, and the recording did not start.
private final class ScriptedInput: @unchecked Sendable {

    final class Run: CaptureRun, @unchecked Sendable {
        let deliver: @Sendable ([Float]) -> Void
        let changed: @Sendable () -> Void
        let format = "scripted"
        let dropped: Int
        private let lock = NSLock()
        private var stops = 0

        init(
            deliver: @escaping @Sendable ([Float]) -> Void,
            changed: @escaping @Sendable () -> Void,
            dropped: Int
        ) {
            self.deliver = deliver
            self.changed = changed
            self.dropped = dropped
        }

        func stop() {
            lock.lock()
            stops += 1
            lock.unlock()
        }

        var timesStopped: Int {
            lock.lock()
            defer { lock.unlock() }
            return stops
        }
    }

    struct NotReady: Error {}

    private let lock = NSLock()
    private var opened: [Run] = []
    private var attempted = 0
    private var failing = 0
    private var droppedPerRun = 0
    private var onAttempt: (@Sendable (Int) -> Void)?
    private var asked: [String?] = []
    private var gate: DispatchSemaphore?

    /// Makes the next `count` attempts to open the input fail.
    func failNext(_ count: Int) {
        lock.lock()
        failing = count
        lock.unlock()
    }

    func dropPerRun(_ frames: Int) {
        lock.lock()
        droppedPerRun = frames
        lock.unlock()
    }

    /// Calls `body` with the number of each attempt to open the input, as it is made.
    func whenAttempted(_ body: @escaping @Sendable (Int) -> Void) {
        lock.lock()
        onAttempt = body
        lock.unlock()
    }

    /// Makes every attempt to open the input wait for `letOpen`, as a real device makes
    /// whoever opens it wait.
    func holdOpenings() {
        lock.lock()
        gate = DispatchSemaphore(value: 0)
        lock.unlock()
    }

    /// Lets one waiting attempt through.
    func letOpen() {
        lock.lock()
        let gate = gate
        lock.unlock()
        gate?.signal()
    }

    /// Every run that opened, oldest first.
    var runs: [Run] {
        lock.lock()
        defer { lock.unlock() }
        return opened
    }

    /// Which microphone each attempt was asked for.
    var chosen: [String?] {
        lock.lock()
        defer { lock.unlock() }
        return asked
    }

    /// How many times the input was asked to open, whether or not it did.
    var attempts: Int {
        lock.lock()
        defer { lock.unlock() }
        return attempted
    }

    var opening: AudioRecorder.Opening {
        { [self] chosen, deliver, changed in
            lock.lock()
            asked.append(chosen)
            attempted += 1
            let number = attempted
            let fails = failing > 0
            if fails { failing -= 1 }
            let run = Run(deliver: deliver, changed: changed, dropped: droppedPerRun)
            if !fails { opened.append(run) }
            let told = onAttempt
            let gate = gate
            lock.unlock()

            told?(number)
            gate?.wait()
            if fails { throw NotReady() }
            return run
        }
    }

    func recorder(pausing pause: TimeInterval = 0) -> AudioRecorder {
        AudioRecorder(opening: opening, restartPause: pause)
    }
}

@Suite("Recording")
struct AudioRecorderTests {

    @Test("keeps what it hears and hands it back once")
    func keepsWhatItHears() throws {
        let input = ScriptedInput()
        let recorder = input.recorder()

        try recorder.start()
        input.runs[0].deliver([1, 2])
        input.runs[0].deliver([3])

        #expect(recorder.samples(from: 0) == [1, 2, 3])
        #expect(recorder.samples(from: 2) == [3])
        #expect(recorder.capturedSeconds == 3 / AudioRecorder.sampleRate)
        #expect(recorder.stop() == [1, 2, 3])
        #expect(recorder.stop() == [])
        #expect(input.runs[0].timesStopped == 1)
    }

    @Test("opens the input afresh for every recording")
    func opensAfresh() throws {
        let input = ScriptedInput()
        let recorder = input.recorder()

        try recorder.start()
        input.runs[0].deliver([1])
        recorder.stop()
        try recorder.start()

        #expect(input.runs.count == 2)
        #expect(recorder.samples(from: 0) == [])
        input.runs[1].deliver([2])
        #expect(recorder.stop() == [2])
    }

    @Test("starting twice is starting once")
    func startingTwice() throws {
        let input = ScriptedInput()
        let recorder = input.recorder()

        try recorder.start()
        input.runs[0].deliver([1])
        try recorder.start()

        #expect(input.runs.count == 1)
        #expect(recorder.stop() == [1])
    }

    /// The fault that was reported: headphones that change their format because they are
    /// being started. The first attempt fails for that reason, and the second, made from
    /// nothing, meets the device as it has become.
    @Test("an input that fails to open is opened a second time at once")
    func opensASecondTime() throws {
        let input = ScriptedInput()
        let recorder = input.recorder()

        input.failNext(1)
        try recorder.start()

        #expect(input.attempts == 2)
        #expect(recorder.inputChanges == 0)
        input.runs[0].deliver([4])
        #expect(recorder.stop() == [4])
    }

    /// The recorder was never the part that stayed broken, the app was, but this is the
    /// half of the promise that lives here.
    @Test("an input that would not start is tried again the next time")
    func aFailedStartIsNotPermanent() throws {
        let input = ScriptedInput()
        let recorder = input.recorder()

        input.failNext(2)
        #expect(throws: ScriptedInput.NotReady.self) { try recorder.start() }
        #expect(input.attempts == 2)
        #expect(recorder.stop() == [])

        try recorder.start()
        input.runs[0].deliver([7])
        #expect(recorder.stop() == [7])
    }

    @Test("carries on with the new device when the input changes")
    func carriesOn() throws {
        let input = ScriptedInput()
        let recorder = input.recorder()

        try recorder.start()
        input.runs[0].deliver([1, 2])
        input.runs[0].changed()
        recorder.settle()

        #expect(input.runs.count == 2)
        #expect(input.runs[0].timesStopped == 1)
        #expect(recorder.inputChanges == 1)
        #expect(recorder.samples(from: 0) == [1, 2])

        input.runs[1].deliver([3])
        #expect(recorder.stop() == [1, 2, 3])
        #expect(input.runs[1].timesStopped == 1)
    }

    @Test("follows the input through several changes")
    func severalChanges() throws {
        let input = ScriptedInput()
        let recorder = input.recorder()

        try recorder.start()
        for change in 0..<3 {
            input.runs[change].deliver([Float(change)])
            input.runs[change].changed()
            recorder.settle()
        }
        input.runs[3].deliver([3])

        #expect(recorder.inputChanges == 3)
        #expect(recorder.stop() == [0, 1, 2, 3])
    }

    @Test("a device that has gone has nothing more to say")
    func ignoresARunAlreadyReplaced() throws {
        let input = ScriptedInput()
        let recorder = input.recorder()

        try recorder.start()
        input.runs[0].changed()
        recorder.settle()

        // The old device again: once more that it changed, and a buffer that was on its way.
        input.runs[0].changed()
        input.runs[0].deliver([9])
        recorder.settle()

        #expect(input.runs.count == 2)
        #expect(recorder.inputChanges == 1)
        input.runs[1].deliver([1])
        #expect(recorder.stop() == [1])
    }

    @Test("tries again when the new device is not ready at once")
    func triesAgain() throws {
        let input = ScriptedInput()
        let recorder = input.recorder()

        try recorder.start()
        input.runs[0].deliver([1])
        input.failNext(3)
        input.runs[0].changed()
        recorder.settle()

        #expect(input.attempts == 5)
        #expect(input.runs.count == 2)
        input.runs[1].deliver([2])
        #expect(recorder.stop() == [1, 2])
    }

    @Test("with no device at all, keeps what it had and stays usable")
    func givesUp() throws {
        let input = ScriptedInput()
        let recorder = input.recorder()

        try recorder.start()
        input.runs[0].deliver([1, 2])
        input.failNext(.max)
        input.runs[0].changed()
        recorder.settle()

        #expect(input.attempts == 1 + AudioRecorder.restartAttempts)
        #expect(recorder.stop() == [1, 2])

        input.failNext(0)
        try recorder.start()
        input.runs[1].deliver([3])
        #expect(recorder.stop() == [3])
    }

    @Test("stopping ends the search for a device")
    func stoppingEndsTheRetries() throws {
        let input = ScriptedInput()
        // Long enough that the stop below lands in the first pause, not after the last.
        let recorder = input.recorder(pausing: 0.2)
        let firstRetryFailed = DispatchSemaphore(value: 0)

        try recorder.start()
        input.runs[0].deliver([1])
        input.failNext(.max)
        input.whenAttempted { number in
            if number == 2 { firstRetryFailed.signal() }
        }
        input.runs[0].changed()
        firstRetryFailed.wait()

        #expect(recorder.stop() == [1])
        recorder.settle()
        #expect(input.attempts < 1 + AudioRecorder.restartAttempts)
    }

    @Test("a search left over from one recording does not open the next one twice")
    func aLeftoverSearchDoesNotStartTheNext() throws {
        let input = ScriptedInput()
        let recorder = input.recorder(pausing: 0.2)
        let firstRetryFailed = DispatchSemaphore(value: 0)

        try recorder.start()
        input.failNext(1)
        input.whenAttempted { number in
            if number == 2 { firstRetryFailed.signal() }
        }
        input.runs[0].changed()
        firstRetryFailed.wait()

        // Stopped and started again while the search for a device is in its pause.
        recorder.stop()
        try recorder.start()
        recorder.settle()

        #expect(input.runs.count == 2)
        #expect(recorder.inputChanges == 0)
        input.runs[1].deliver([5])
        #expect(recorder.stop() == [5])
    }

    @Test("asks for the chosen microphone, at the start and after a change")
    func asksForTheChosenMicrophone() throws {
        let input = ScriptedInput()
        let recorder = input.recorder()

        try recorder.start()
        recorder.stop()
        recorder.microphoneUID = "the-display"
        try recorder.start()
        input.runs[1].changed()
        recorder.settle()
        recorder.stop()
        recorder.microphoneUID = nil
        try recorder.start()
        recorder.stop()

        #expect(input.chosen == [nil, "the-display", "the-display", nil])
    }

    @Test("counts dropped frames across every device of a recording")
    func countsDropped() throws {
        let input = ScriptedInput()
        let recorder = input.recorder()
        input.dropPerRun(4)

        try recorder.start()
        #expect(recorder.dropped == 4)
        input.runs[0].changed()
        recorder.settle()
        #expect(recorder.dropped == 8)
        recorder.stop()
        #expect(recorder.dropped == 8)

        try recorder.start()
        #expect(recorder.dropped == 4)
        recorder.stop()
    }

    // MARK: - Without waiting

    /// Collects what `begin` and `finish` report, from whichever thread they report on.
    private final class Reports: @unchecked Sendable {
        private let lock = NSLock()
        private var openings: [Bool] = []
        private var recordings: [[Float]] = []

        func opened(_ result: Result<Void, any Error>) {
            lock.lock()
            openings.append((try? result.get()) != nil)
            lock.unlock()
        }

        func recorded(_ samples: [Float]) {
            lock.lock()
            recordings.append(samples)
            lock.unlock()
        }

        /// Whether each `begin` so far opened, oldest first.
        var opens: [Bool] {
            lock.lock()
            defer { lock.unlock() }
            return openings
        }

        /// What each `finish` so far handed over, oldest first.
        var takes: [[Float]] {
            lock.lock()
            defer { lock.unlock() }
            return recordings
        }
    }

    /// The reason it exists: the key is held, the indicator has to appear, and the
    /// device takes half a second to open.
    @Test("beginning does not wait for the device")
    func beginsWithoutWaiting() {
        let input = ScriptedInput()
        let recorder = input.recorder()
        let reports = Reports()
        let attempted = DispatchSemaphore(value: 0)
        input.holdOpenings()
        input.whenAttempted { _ in attempted.signal() }

        recorder.begin(reports.opened)
        // Back here with the device still opening, and able to ask what has been heard.
        attempted.wait()
        #expect(reports.opens == [])
        #expect(recorder.recentPeak() == 0)
        #expect(recorder.samples(from: 0) == [])

        input.letOpen()
        recorder.drain()
        #expect(reports.opens == [true])
        input.runs[0].deliver([1, 2])
        #expect(recorder.recentPeak() == 2)

        recorder.finish(reports.recorded)
        recorder.drain()
        #expect(reports.takes == [[1, 2]])
        #expect(input.runs[0].timesStopped == 1)
    }

    @Test("a recording ended while its device was opening closes it, with nothing in it")
    func endedBeforeItOpened() {
        let input = ScriptedInput()
        let recorder = input.recorder()
        let reports = Reports()
        let attempted = DispatchSemaphore(value: 0)
        input.holdOpenings()
        input.whenAttempted { _ in attempted.signal() }

        recorder.begin(reports.opened)
        attempted.wait()
        recorder.finish(reports.recorded)
        #expect(reports.takes == [])

        input.letOpen()
        recorder.drain()
        #expect(reports.opens == [true])
        #expect(reports.takes == [[]])
        #expect(input.runs.count == 1)
        #expect(input.runs[0].timesStopped == 1)
    }

    /// Let go too soon, and pressed again at once: the second press must not be taken
    /// for the first, nor find the device still held by it.
    @Test("a recording begun straight after one that was abandoned waits its turn")
    func theNextWaitsItsTurn() {
        let input = ScriptedInput()
        let recorder = input.recorder()
        let reports = Reports()
        let attempted = DispatchSemaphore(value: 0)
        input.holdOpenings()
        input.whenAttempted { _ in attempted.signal() }

        recorder.begin(reports.opened)
        attempted.wait()
        recorder.finish(reports.recorded)
        recorder.begin(reports.opened)
        input.letOpen()
        input.letOpen()
        recorder.drain()

        #expect(reports.opens == [true, true])
        #expect(input.runs.count == 2)
        #expect(input.runs[0].timesStopped == 1)
        #expect(input.runs[1].timesStopped == 0)

        input.runs[0].deliver([9])
        input.runs[1].deliver([5])
        recorder.finish(reports.recorded)
        recorder.drain()
        #expect(reports.takes == [[], [5]])
    }

    /// The microphone is opened when the key goes down, and a key is tapped far more
    /// often than it is held. Taps that came and went while the first was still opening
    /// must not each open the microphone in turn.
    @Test("a recording ended before its turn came is never opened")
    func endedBeforeItsTurn() {
        let input = ScriptedInput()
        let recorder = input.recorder()
        let reports = Reports()
        let attempted = DispatchSemaphore(value: 0)
        input.holdOpenings()
        input.whenAttempted { _ in attempted.signal() }

        // The first is opening when it is ended. Three more come and go behind it.
        recorder.begin(reports.opened)
        attempted.wait()
        recorder.finish(reports.recorded)
        for _ in 1...3 {
            recorder.begin(reports.opened)
            recorder.finish(reports.recorded)
        }
        // And then one that is meant.
        recorder.begin(reports.opened)
        input.letOpen()
        input.letOpen()
        recorder.drain()

        #expect(reports.opens == [true, false, false, false, true])
        #expect(input.attempts == 2)
        #expect(input.runs[0].timesStopped == 1)
        input.runs[1].deliver([8])
        recorder.finish(reports.recorded)
        recorder.drain()
        #expect(reports.takes == [[], [], [], [], [8]])
    }

    /// Opened before anyone was asked to speak, so that it is listening when they are.
    @Test("what was heard before the sentence began can be dropped without stopping")
    func discardsWhatCameFirst() throws {
        let input = ScriptedInput()
        let recorder = input.recorder()

        try recorder.start()
        input.runs[0].deliver([1, 2, 3])
        recorder.discardCaptured()
        #expect(recorder.samples(from: 0) == [])
        #expect(recorder.capturedSeconds == 0)
        input.runs[0].deliver([4, 5])
        #expect(recorder.samples(from: 1) == [5])
        #expect(recorder.stop() == [4, 5])
        #expect(input.runs.count == 1)
    }

    @Test("a device that will not open is reported, and the next beginning tries again")
    func aRefusalIsReported() {
        let input = ScriptedInput()
        let recorder = input.recorder()
        let reports = Reports()

        input.failNext(2)
        recorder.begin(reports.opened)
        recorder.drain()
        #expect(reports.opens == [false])
        #expect(input.attempts == 2)

        recorder.begin(reports.opened)
        recorder.drain()
        #expect(reports.opens == [false, true])
        input.runs[0].deliver([3])
        recorder.finish(reports.recorded)
        recorder.drain()
        #expect(reports.takes == [[3]])
    }

    @Test("choosing a microphone does not wait for one that is opening")
    func choosingDoesNotWait() {
        let input = ScriptedInput()
        let recorder = input.recorder()
        let reports = Reports()
        let attempted = DispatchSemaphore(value: 0)
        input.holdOpenings()
        input.whenAttempted { _ in attempted.signal() }

        recorder.begin(reports.opened)
        attempted.wait()
        // Would never come back if this needed what the opening holds.
        recorder.microphoneUID = "the-display"
        #expect(recorder.microphoneUID == "the-display")

        input.letOpen()
        recorder.finish()
        recorder.drain()
        #expect(input.chosen == [nil])
    }
}
