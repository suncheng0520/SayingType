import Foundation
import Testing

@testable import SayingTypePhone

/// A model that does what a test says, when the test says, and keeps the order in which
/// things were asked of it and ended.
private actor ScriptedModel: ChosenModel {

    enum Entry: Equatable, Sendable {
        case loadBegan, loadEnded, letGo, writeBegan, writeEnded, calledOff
    }

    struct Refusal: Error {}

    private(set) var log: [Entry] = []
    private var watchers: [CheckedContinuation<Void, Never>] = []
    private var loads: [CheckedContinuation<Void, any Error>] = []
    private var writes: [Int: CheckedContinuation<String?, any Error>] = [:]
    private var writesAsked = 0
    private var writesCalledOff: Set<Int> = []
    /// Deaf to being called off, as a decode stuck in one long compute is.
    private var isDeaf = false

    private func note(_ entry: Entry) {
        log.append(entry)
        wake()
    }

    private func wake() {
        let waiting = watchers
        watchers = []
        for watcher in waiting { watcher.resume() }
    }

    /// The log, once it has this many entries.
    func log(of count: Int) async -> [Entry] {
        while log.count < count {
            await withCheckedContinuation { watchers.append($0) }
        }
        return log
    }

    func beDeaf() { isDeaf = true }

    // MARK: What the runner asks

    func load() async throws {
        note(.loadBegan)
        defer { note(.loadEnded) }
        try await withCheckedThrowingContinuation {
            loads.append($0)
            wake()
        }
    }

    func letGo() async {
        note(.letGo)
    }

    func write(_ samples: [Float]) async throws -> String? {
        writesAsked += 1
        let number = writesAsked
        note(.writeBegan)
        defer { note(.writeEnded) }
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                if writesCalledOff.contains(number), !isDeaf {
                    continuation.resume(throwing: CancellationError())
                } else {
                    writes[number] = continuation
                    wake()
                }
            }
        } onCancel: {
            Task { await self.callOff(number) }
        }
    }

    private func callOff(_ number: Int) {
        writesCalledOff.insert(number)
        note(.calledOff)
        guard !isDeaf, let write = writes.removeValue(forKey: number) else { return }
        write.resume(throwing: CancellationError())
    }

    // MARK: What a test says happens

    /// Each waits for what it is to end, so that a test need not time it.
    func finishLoad() async {
        while loads.isEmpty { await withCheckedContinuation { watchers.append($0) } }
        loads.removeFirst().resume()
    }

    func failLoad() async {
        while loads.isEmpty { await withCheckedContinuation { watchers.append($0) } }
        loads.removeFirst().resume(throwing: Refusal())
    }

    /// The write that is waiting ends this way.
    func end(_ result: Result<String?, any Error>) async {
        while writes.isEmpty { await withCheckedContinuation { watchers.append($0) } }
        guard let number = writes.keys.min(), let write = writes.removeValue(forKey: number)
        else { return }
        write.resume(with: result)
    }
}

/// A clock on which time passes when a test says so.
private actor ScriptedClock {

    private struct Sleeper {
        let seconds: TimeInterval
        let continuation: CheckedContinuation<Void, any Error>
    }

    private var sleepers: [Int: Sleeper] = [:]
    private var cancelled: Set<Int> = []
    private var asked = 0
    private var watchers: [CheckedContinuation<Void, Never>] = []
    /// A sleep that is cancelled returns as if its time had passed, which is the worst a
    /// clock may do: whoever slept has to look for itself.
    private var returnsWhenCancelled = false
    /// A sleep that is cancelled stays asleep until `wakeTheCancelled()`, and returns
    /// then as if its time had passed. This is how a test chooses the moment an old
    /// timer wakes: in the middle of the sentence after its own.
    private var keepsTheCancelled = false
    private var kept: [CheckedContinuation<Void, any Error>] = []

    func returnWhenCancelled() { returnsWhenCancelled = true }

    func keepTheCancelled() { keepsTheCancelled = true }

    /// Wakes every cancelled sleep that was kept, and says how many there were.
    @discardableResult
    func wakeTheCancelled() -> Int {
        let all = kept
        kept = []
        keepsTheCancelled = false
        returnsWhenCancelled = true
        for continuation in all { continuation.resume() }
        return all.count
    }

    func sleep(_ seconds: TimeInterval) async throws {
        asked += 1
        let number = asked
        try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                if cancelled.contains(number) {
                    end(continuation)
                } else {
                    sleepers[number] = Sleeper(seconds: seconds, continuation: continuation)
                    let waiting = watchers
                    watchers = []
                    for watcher in waiting { watcher.resume() }
                }
            }
        } onCancel: {
            Task { await self.cancel(number) }
        }
    }

    private func cancel(_ number: Int) {
        cancelled.insert(number)
        guard let sleeper = sleepers.removeValue(forKey: number) else { return }
        end(sleeper.continuation)
    }

    private func end(_ continuation: CheckedContinuation<Void, any Error>) {
        if keepsTheCancelled {
            kept.append(continuation)
        } else if returnsWhenCancelled {
            continuation.resume()
        } else {
            continuation.resume(throwing: CancellationError())
        }
    }

    /// The lengths of the sleeps that are still asleep.
    var asleep: [TimeInterval] { sleepers.values.map(\.seconds).sorted() }

    /// This long passes for whoever sleeps that long: waits until somebody does.
    func pass(_ seconds: TimeInterval) async {
        while true {
            if let (number, sleeper) = sleepers.first(where: { $0.value.seconds == seconds }) {
                sleepers[number] = nil
                sleeper.continuation.resume()
                return
            }
            await withCheckedContinuation { watchers.append($0) }
        }
    }
}

/// What the runner said happened, as words, and a way to wait for one of them.
@MainActor
private final class Said {
    private(set) var all: [String] = []
    private var watchers: [CheckedContinuation<Void, Never>] = []

    func add(_ event: ModelRunner.Event) {
        let words: String
        switch event {
        case .made: words = "made"
        case .loading(let take): words = "loading \(take)"
        case .loaded(let take, _): words = "loaded \(take)"
        case .wouldNotLoad(let take, _): words = "would not load \(take)"
        case .letGo: words = "let go"
        case .asked: words = "asked"
        case .answered(_, let silence): words = silence ? "silence" : "answered"
        case .handedOver(let why): words = "handed over, \(why.rawValue)"
        case .refused: words = "refused"
        case .stopped: words = "stopped"
        case .givenUp: words = "given up"
        case .lookedAgain: words = "looked again"
        }
        all.append(words)
        let waiting = watchers
        watchers = []
        for watcher in waiting { watcher.resume() }
    }

    /// Waits until this has been said this many times.
    func heard(_ words: String, times: Int = 1) async {
        while all.count(where: { $0 == words }) < times {
            await withCheckedContinuation { watchers.append($0) }
        }
    }

    func count(_ words: String) -> Int { all.count { $0 == words } }
}

@MainActor
private final class Box<Value> {
    var value: Value
    init(_ value: Value) { self.value = value }
}

/// Hands a value to whoever waits for it, once, whoever offers first.
@MainActor
private final class Once<Value: Sendable> {
    private var continuation: CheckedContinuation<Value, Never>?
    init(_ continuation: CheckedContinuation<Value, Never>) { self.continuation = continuation }

    func resume(_ value: Value) {
        continuation?.resume(returning: value)
        continuation = nil
    }
}

@Suite(
    "The model on the phone, carried out: one chain, one writer, no stale timer",
    .timeLimit(.minutes(1)))
@MainActor
struct ModelRunnerTests {

    private let model = ScriptedModel()
    private let clock = ScriptedClock()
    private let said = Said()
    private let memory = Box<Int?>(nil)
    private let made = Box(0)
    /// What the runner said of the mark of a load under way, in order.
    private let marks = Box<[Bool]>([])
    private let runner: ModelRunner

    private let sound = [Float](repeating: 0, count: 16_000 * 10)
    /// What a recording of ten seconds has: a second and a half and a tenth of it.
    private let deadline = 2.5

    init() {
        let model = model
        let clock = clock
        let made = made
        let memory = memory
        let said = said
        let marks = marks
        runner = ModelRunner(
            make: {
                // The mark is there before a model is so much as made.
                #expect(marks.value.last == true)
                made.value += 1
                return model
            },
            memoryLeft: { memory.value },
            markLoad: { marks.value.append($0) },
            sleep: { try await clock.sleep($0) },
            uptime: { 0 })
        runner.onEvent = { said.add($0) }
    }

    /// Chosen, on the phone, the app in front: the first load is asked for.
    private func hold() async {
        runner.settings(isChosen: true, isOnThePhone: true)
        runner.cameToFront()
        #expect(await model.log(of: 1) == [.loadBegan])
    }

    /// The same with the load finished.
    private func load() async {
        await hold()
        await model.finishLoad()
        await said.heard("loaded 1")
        #expect(runner.use.isLoaded)
    }

    /// Long enough for anything that was going to happen by mistake to have happened.
    private func pause() async {
        try? await Task.sleep(for: .milliseconds(60))
    }

    /// How long a test may wait for what it expects, in real time. Each takes well under
    /// a second.
    private static let patience: Duration = .seconds(10)

    /// Runs a test's body, and ends the test when the body has not ended in time.
    ///
    /// A runner that drops something leaves its test waiting for what never comes: a
    /// sentence nobody hands back, a load nobody reports. Those waits do not hear a
    /// cancellation, so the suite's time limit does not end them, and a test that waits
    /// for ever says nothing. The body is left where it waits, and the test fails.
    private func ending(
        sourceLocation: SourceLocation = #_sourceLocation,
        _ body: @escaping @MainActor @Sendable () async -> Void
    ) async {
        let ended: Bool = await withCheckedContinuation { continuation in
            let once = Once(continuation)
            let limit = Task { @MainActor in
                try? await Task.sleep(for: Self.patience)
                once.resume(false)
            }
            Task { @MainActor in
                await body()
                limit.cancel()
                once.resume(true)
            }
        }
        if !ended {
            Issue.record(
                "waited ten seconds for something that never came", sourceLocation: sourceLocation)
        }
    }

    // MARK: - Somebody who never chose it

    @Test("never chosen: no model is made, whatever the app does and however often")
    func neverChosen() async {
        await ending {
            runner.settings(isChosen: false, isOnThePhone: true)
            for _ in 0..<3 {
                runner.cameToFront()
                runner.windowWentUp()
                runner.recordingBegan()
                #expect(await runner.write(sound, seconds: 10) == .builtIn(.notChosen))
                runner.memoryWarning()
                runner.windowWentDown()
                runner.leftTheFront()
            }
            await pause()
            #expect(made.value == 0)
            #expect(said.all.isEmpty)
            #expect(await model.log.isEmpty)
            #expect(await clock.asleep.isEmpty)
            // Nothing was marked and nothing unmarked: there was never a load.
            #expect(marks.value.isEmpty)
        }
    }

    @Test("chosen and its files not there: no model is made either, and the sentence says why")
    func notThere() async {
        await ending {
            runner.settings(isChosen: true, isOnThePhone: false)
            runner.cameToFront()
            runner.recordingBegan()
            #expect(await runner.write(sound, seconds: 10) == .builtIn(.notOnThePhone))
            await pause()
            #expect(made.value == 0)
            #expect(said.all.isEmpty)
        }
    }

    @Test("the model is made at the first load, and that one is used from then on")
    func madeOnce() async {
        await ending {
            await load()
            #expect(made.value == 1)
            runner.leftTheFront()
            runner.cameToFront()
            #expect(
                await model.log(of: 4) == [.loadBegan, .loadEnded, .letGo, .loadBegan])
            await model.finishLoad()
            await said.heard("loaded 2")
            #expect(made.value == 1)
            #expect(said.count("made") == 1)
        }
    }

    // MARK: - One chain

    @Test("a letting go and the load after it each wait for what was asked before them")
    func inOrder() async {
        await ending {
            await hold()
            // Left and back at once, while the first load is still under way.
            runner.leftTheFront()
            runner.cameToFront()
            await pause()
            #expect(await model.log == [.loadBegan])
            await model.finishLoad()
            // Had the second load overtaken the letting go, it would stand before it here.
            #expect(
                await model.log(of: 4) == [.loadBegan, .loadEnded, .letGo, .loadBegan])
            await model.finishLoad()
            await said.heard("loaded 2")
            #expect(runner.use.isLoaded)
            #expect(await model.log == [.loadBegan, .loadEnded, .letGo, .loadBegan, .loadEnded])
        }
    }

    @Test("a memory warning during a decode: the answer is taken, and the model goes after it")
    func warningMidDecode() async {
        await ending {
            await load()
            async let outcome = runner.write(sound, seconds: 10)
            #expect(await model.log(of: 3).last == .writeBegan)
            runner.memoryWarning()
            await pause()
            #expect(await model.log.last == .writeBegan)
            await model.end(.success("第一句"))
            #expect(await outcome == .wrote("第一句"))
            #expect(
                await model.log(of: 5) == [
                    .loadBegan, .loadEnded, .writeBegan, .writeEnded, .letGo,
                ])
        }
    }

    // MARK: - A sentence

    @Test("it answers in time: that is the sentence, and nothing is left waiting")
    func answers() async {
        await ending {
            await load()
            #expect(runner.plan(seconds: 10) == .model(deadline: deadline))
            async let outcome = runner.write(sound, seconds: 10)
            #expect(await model.log(of: 3).last == .writeBegan)
            #expect(runner.use.isAsked)
            await model.end(.success("第一句"))
            #expect(await outcome == .wrote("第一句"))
            #expect(!runner.use.isAsked)
            await pause()
            #expect(await clock.asleep.isEmpty)
            #expect(said.all == ["made", "loading 1", "loaded 1", "asked", "answered"])
        }
    }

    @Test("it hears nothing: silence is its answer, and the built-in one is not asked")
    func silence() async {
        await ending {
            await load()
            async let outcome = runner.write(sound, seconds: 10)
            #expect(await model.log(of: 3).last == .writeBegan)
            await model.end(.success(nil))
            #expect(await outcome == .silence)
            #expect(runner.use.standing == .usable)
        }
    }

    @Test("it throws: the built-in one writes the sentence, and the model is let go and rests")
    func refuses() async {
        await ending {
            await load()
            async let outcome = runner.write(sound, seconds: 10)
            #expect(await model.log(of: 3).last == .writeBegan)
            await model.end(.failure(ScriptedModel.Refusal()))
            #expect(await outcome == .builtIn(.refused))
            #expect(
                await model.log(of: 5) == [
                    .loadBegan, .loadEnded, .writeBegan, .writeEnded, .letGo,
                ])
            #expect(runner.use.standing == .resting)
            #expect(await runner.write(sound, seconds: 10) == .builtIn(.resting))
            await pause()
            #expect(await clock.asleep.isEmpty)
            // The app is next on the screen: it is tried again.
            runner.leftTheFront()
            runner.cameToFront()
            #expect(await model.log(of: 6).last == .loadBegan)
        }
    }

    @Test("time up in a decode: the built-in one has the sentence, and the decode is called off")
    func late() async {
        await ending {
            await load()
            async let outcome = runner.write(sound, seconds: 10)
            #expect(await model.log(of: 3).last == .writeBegan)
            await clock.pass(deadline)
            #expect(await outcome == .builtIn(.late))
            // It was called off, and said so: a cancellation, which is not a refusal.
            await said.heard("stopped")
            #expect(await model.log.contains(.calledOff))
            #expect(runner.use.standing == .usable)
            #expect(!runner.use.isCallingOff)
            #expect(runner.use.trouble == .late)
            #expect(said.count("refused") == 0)
            await pause()
            // The wait for it to stop is over, and nothing is left counting.
            #expect(await clock.asleep.isEmpty)
            #expect(!(await model.log.contains(.letGo)))
            #expect(runner.plan(seconds: 10) == .model(deadline: deadline))
        }
    }

    @Test("called off and never back: given up, and nothing is asked of it or waits for it again")
    func hangs() async {
        await ending {
            await load()
            await model.beDeaf()
            async let outcome = runner.write(sound, seconds: 10)
            #expect(await model.log(of: 3).last == .writeBegan)
            await clock.pass(deadline)
            #expect(await outcome == .builtIn(.late))
            // Not yet back: the next sentence is not put behind it.
            #expect(runner.use.isCallingOff)
            #expect(await runner.write(sound, seconds: 10) == .builtIn(.stillStopping))
            await clock.pass(ModelUse.longestCallingOff)
            await said.heard("given up")
            #expect(runner.use.standing == .givenUp)
            #expect(await runner.write(sound, seconds: 10) == .builtIn(.givenUp))
            // Whatever the app does from here, the model is asked nothing.
            runner.leftTheFront()
            runner.cameToFront()
            runner.windowWentUp()
            runner.recordingBegan()
            runner.memoryWarning()
            runner.settings(isChosen: false, isOnThePhone: true)
            runner.settings(isChosen: true, isOnThePhone: true)
            await pause()
            #expect(
                await model.log == [.loadBegan, .loadEnded, .writeBegan, .calledOff])
            #expect(await clock.asleep.isEmpty)
            // And if it does come back, hours later, that is no sentence.
            await model.end(.success("太晚了"))
            await pause()
            #expect(runner.use.standing == .givenUp)
            #expect(said.count("answered") == 0)
        }
    }

    @Test("what it says after the hand-over is not that sentence, and not the next one's")
    func answerAfterHandOver() async {
        await ending {
            await load()
            await model.beDeaf()
            async let first = runner.write(sound, seconds: 10)
            #expect(await model.log(of: 3).last == .writeBegan)
            await clock.pass(deadline)
            #expect(await first == .builtIn(.late))
            // It finished after all, inside the time it has to stop.
            await model.end(.success("第一句"))
            await said.heard("stopped")
            #expect(said.count("answered") == 0)
            #expect(runner.use.standing == .usable)
            await pause()
            #expect(await clock.asleep.isEmpty)
            // The next sentence is its own.
            async let second = runner.write(sound, seconds: 10)
            #expect(await model.log(of: 6).last == .writeBegan)
            await model.end(.success("第二句"))
            #expect(await second == .wrote("第二句"))
        }
    }

    @Test("a cancellation nobody asked for is not a refusal, and does not give the model up")
    func cancelledByItself() async {
        await ending {
            await load()
            async let outcome = runner.write(sound, seconds: 10)
            #expect(await model.log(of: 3).last == .writeBegan)
            await model.end(.failure(CancellationError()))
            // The sentence cannot wait for an attempt that is over: it is handed over now.
            #expect(await outcome == .builtIn(.late))
            #expect(runner.use.standing == .usable)
            #expect(!runner.use.isCallingOff)
            #expect(said.count("refused") == 0)
            await pause()
            #expect(await clock.asleep.isEmpty)
            #expect(said.count("given up") == 0)
            #expect(runner.plan(seconds: 10) == .model(deadline: deadline))
        }
    }

    @Test("a second sentence while the first is the model's is the built-in one's")
    func twoAtOnce() async {
        await ending {
            await load()
            async let first = runner.write(sound, seconds: 10)
            #expect(await model.log(of: 3).last == .writeBegan)
            #expect(runner.plan(seconds: 10) == .builtIn(.stillStopping))
            #expect(await runner.write(sound, seconds: 10) == .builtIn(.stillStopping))
            await model.end(.success("第一句"))
            #expect(await first == .wrote("第一句"))
            #expect(await model.log.count { $0 == .writeBegan } == 1)
        }
    }

    // MARK: - The mark of a load under way

    @Test("a load is marked before it can begin, and unmarked when it has ended")
    func markedWhileLoading() async {
        await ending {
            runner.settings(isChosen: true, isOnThePhone: true)
            runner.cameToFront()
            // Said in the same breath as the load is asked for: nothing has run yet.
            #expect(marks.value == [true])
            #expect(await model.log(of: 1) == [.loadBegan])
            #expect(marks.value == [true])
            await model.finishLoad()
            await said.heard("loaded 1")
            #expect(marks.value == [true, false])
            // A sentence, a recording and the app going away leave it alone.
            async let outcome = runner.write(sound, seconds: 10)
            #expect(await model.log(of: 3).last == .writeBegan)
            await model.end(.success("好"))
            #expect(await outcome == .wrote("好"))
            runner.leftTheFront()
            await said.heard("let go")
            #expect(marks.value == [true, false])
        }
    }

    @Test("a load that fails is unmarked too: the app is still here")
    func unmarkedWhenALoadFails() async {
        await ending {
            await hold()
            #expect(marks.value == [true])
            await model.failLoad()
            await said.heard("would not load 1")
            #expect(marks.value == [true, false])
        }
    }

    @Test("behind another app with no window, the mark goes at once, though the load goes on")
    func unmarkedBehind() async {
        await ending {
            await hold()
            runner.leftTheFront()
            // An app the phone suspends here and ends later has not crashed.
            #expect(marks.value == [true, false])
            await model.finishLoad()
            await said.heard("let go")
            #expect(marks.value == [true, false])
        }
    }

    @Test("behind another app with the window up, the mark stays until the window goes")
    func markedBehindTheWindow() async {
        await ending {
            await hold()
            runner.windowWentUp()
            runner.leftTheFront()
            #expect(marks.value == [true])
            runner.windowWentDown()
            #expect(marks.value == [true, false])
            await model.finishLoad()
            await said.heard("let go")
            #expect(marks.value == [true, false])
        }
    }

    @Test("back in front with the first load still under way: marked again, until the last ends")
    func markedAgain() async {
        await ending {
            await hold()
            runner.leftTheFront()
            runner.cameToFront()
            #expect(marks.value == [true, false, true])
            // The first load ends, and the second has not begun: still marked.
            await model.finishLoad()
            #expect(await model.log(of: 4) == [.loadBegan, .loadEnded, .letGo, .loadBegan])
            #expect(marks.value == [true, false, true])
            await model.finishLoad()
            await said.heard("loaded 2")
            #expect(marks.value == [true, false, true, false])
        }
    }

    @Test("back in front and short of memory, with a load still under way: marked all the same")
    func markedAgainWithNoNewLoad() async {
        await ending {
            await hold()
            runner.leftTheFront()
            #expect(marks.value == [true, false])
            memory.value = 100
            runner.cameToFront()
            // No second load was asked for, and the first is still the app's risk.
            #expect(runner.use.trouble == .memoryShort)
            #expect(marks.value == [true, false, true])
            await model.finishLoad()
            await said.heard("let go")
            #expect(marks.value == [true, false, true, false])
        }
    }

    @Test("settled is when all that was asked has been carried out")
    func settled() async {
        await ending {
            await hold()
            runner.settings(isChosen: false, isOnThePhone: true)
            let done = Box(false)
            let waiting = Task { @MainActor in
                #expect(await runner.settled())
                done.value = true
            }
            await pause()
            // The load has not ended, and the letting go waits behind it.
            #expect(!done.value)
            await model.finishLoad()
            await waiting.value
            #expect(await model.log == [.loadBegan, .loadEnded, .letGo])
            // And with nothing asked, at once. No timer is left behind by either.
            #expect(await runner.settled())
            await pause()
            #expect(await clock.asleep.isEmpty)
        }
    }

    @Test("a decode that hangs is not waited for: so long and no longer, and given up, not at all")
    func settledDoesNotWaitForAHang() async {
        await ending {
            await load()
            await model.beDeaf()
            async let outcome = runner.write(sound, seconds: 10)
            #expect(await model.log(of: 3).last == .writeBegan)
            // Somebody deletes the model while it hangs: it is to be let go, which waits
            // behind the decode that does not end.
            runner.settings(isChosen: false, isOnThePhone: false)
            async let settled = runner.settled()
            await clock.pass(ModelRunner.longestToSettle)
            #expect(await !settled)
            // The sentence has its writer all the same, and the model is given up.
            await clock.pass(deadline)
            #expect(await outcome == .builtIn(.late))
            await clock.pass(ModelUse.longestCallingOff)
            await said.heard("given up")
            #expect(await clock.asleep.isEmpty)
            #expect(await !runner.settled())
            await pause()
            #expect(await clock.asleep.isEmpty)
            // Should it end after all, it is let go then.
            await model.end(.success("晚了"))
            await said.heard("let go")
        }
    }

    @Test("settled waits for what was asked while it waited, too")
    func settledAfterWhatCameMeanwhile() async {
        await ending {
            await hold()
            let done = Box(false)
            let waiting = Task { @MainActor in
                #expect(await runner.settled())
                done.value = true
            }
            await pause()
            #expect(!done.value)
            // Asked while it waits: the model let go, and loaded a second time.
            runner.leftTheFront()
            runner.cameToFront()
            await model.finishLoad()
            #expect(await model.log(of: 4) == [.loadBegan, .loadEnded, .letGo, .loadBegan])
            await pause()
            // What it began waiting for has ended, and the second load has not.
            #expect(!done.value)
            await model.finishLoad()
            await waiting.value
            #expect(runner.use.isLoaded)
        }
    }

    // MARK: - Stale timers

    @Test("a deadline whose sentence was answered does nothing to the sentence after")
    func staleDeadline() async {
        await ending {
            await clock.keepTheCancelled()
            await load()
            async let first = runner.write(sound, seconds: 10)
            #expect(await model.log(of: 3).last == .writeBegan)
            await model.end(.success("第一句"))
            #expect(await first == .wrote("第一句"))
            async let second = runner.write(sound, seconds: 10)
            #expect(await model.log(of: 5).last == .writeBegan)
            // The first sentence's clock returns now, in the middle of the second, as if
            // its time had passed.
            await pause()
            #expect(await clock.wakeTheCancelled() == 1)
            await pause()
            #expect(runner.use.isAsked)
            await model.end(.success("第二句"))
            #expect(await second == .wrote("第二句"))
            #expect(said.count("handed over, late") == 0)
        }
    }

    @Test("a wait for a decode to stop, which did, does not give the model up afterwards")
    func staleCallingOff() async {
        await ending {
            await clock.keepTheCancelled()
            await load()
            async let first = runner.write(sound, seconds: 10)
            #expect(await model.log(of: 3).last == .writeBegan)
            await clock.pass(deadline)
            #expect(await first == .builtIn(.late))
            await said.heard("stopped")
            async let second = runner.write(sound, seconds: 10)
            #expect(await model.log(of: 6).last == .writeBegan)
            // The wait for the first to stop returns now, in the middle of the second, as
            // if two seconds had passed.
            await pause()
            #expect(await clock.wakeTheCancelled() == 1)
            await pause()
            #expect(runner.use.standing == .usable)
            #expect(runner.use.isAsked)
            #expect(said.count("given up") == 0)
            await model.end(.success("第二句"))
            #expect(await second == .wrote("第二句"))
        }
    }

    // MARK: - A sentence and a load

    @Test("still loading when the time is up: the built-in one, and the model is never asked")
    func loadTooSlow() async {
        await ending {
            await hold()
            runner.recordingBegan()
            async let first = runner.write(sound, seconds: 10)
            await said.heard("asked")
            await clock.pass(deadline)
            #expect(await first == .builtIn(.notLoadedInTime))
            #expect(!runner.use.isCallingOff)
            // Until that load is there, no sentence waits for it again.
            #expect(runner.plan(seconds: 10) == .builtIn(.notLoadedInTime))
            #expect(await runner.write(sound, seconds: 10) == .builtIn(.notLoadedInTime))
            await model.finishLoad()
            await said.heard("loaded 1")
            await pause()
            // The sentence that waited was not given to the model when the load came.
            #expect(await model.log == [.loadBegan, .loadEnded])
            #expect(await clock.asleep.isEmpty)
            #expect(runner.use.standing == .usable)
            async let second = runner.write(sound, seconds: 10)
            #expect(await model.log(of: 3).last == .writeBegan)
            await model.end(.success("第二句"))
            #expect(await second == .wrote("第二句"))
        }
    }

    @Test("the load arrives inside the sentence's time: the model writes it")
    func loadInTime() async {
        await ending {
            await hold()
            async let outcome = runner.write(sound, seconds: 10)
            await said.heard("asked")
            await pause()
            #expect(await model.log == [.loadBegan])
            await model.finishLoad()
            #expect(await model.log(of: 3) == [.loadBegan, .loadEnded, .writeBegan])
            await model.end(.success("第一句"))
            #expect(await outcome == .wrote("第一句"))
        }
    }

    @Test("it will not load with a sentence waiting: the built-in one, and nothing is decoded")
    func loadFails() async {
        await ending {
            await hold()
            async let outcome = runner.write(sound, seconds: 10)
            await said.heard("asked")
            await model.failLoad()
            #expect(await outcome == .builtIn(.wouldNotLoad))
            #expect(await model.log(of: 3) == [.loadBegan, .loadEnded, .letGo])
            #expect(runner.use.standing == .resting)
            await pause()
            #expect(await model.log == [.loadBegan, .loadEnded, .letGo])
            #expect(await clock.asleep.isEmpty)
        }
    }

    @Test("let go while a sentence only waits for the load: handed over at once, not decoded")
    func letGoWhileWaiting() async {
        await ending {
            await hold()
            async let outcome = runner.write(sound, seconds: 10)
            await said.heard("asked")
            runner.memoryWarning()
            #expect(await outcome == .builtIn(.memoryShort))
            await model.finishLoad()
            #expect(await model.log(of: 3) == [.loadBegan, .loadEnded, .letGo])
            await pause()
            #expect(await model.log == [.loadBegan, .loadEnded, .letGo])
            #expect(!runner.use.isLoaded)
            #expect(await clock.asleep.isEmpty)
        }
    }

    // MARK: - Where the app is

    @Test("the app leaves the front in a decode: the built-in one, then the model is let go")
    func leftMidDecode() async {
        await ending {
            await load()
            async let outcome = runner.write(sound, seconds: 10)
            #expect(await model.log(of: 3).last == .writeBegan)
            runner.leftTheFront()
            #expect(await outcome == .builtIn(.lostItsPlace))
            await said.heard("let go")
            #expect(
                await model.log == [
                    .loadBegan, .loadEnded, .writeBegan, .calledOff, .writeEnded, .letGo,
                ])
            #expect(!runner.use.isCallingOff)
            #expect(runner.use.standing == .usable)
            await pause()
            #expect(await clock.asleep.isEmpty)
        }
    }

    @Test("in front and told so again: a model that is resting is not tried on that account")
    func inFrontAlready() async {
        await ending {
            await load()
            async let outcome = runner.write(sound, seconds: 10)
            #expect(await model.log(of: 3).last == .writeBegan)
            await model.end(.failure(ScriptedModel.Refusal()))
            #expect(await outcome == .builtIn(.refused))
            await said.heard("let go")
            // The system asked something, or the app switcher came and went.
            runner.cameToFront()
            runner.cameToFront()
            await pause()
            #expect(runner.use.standing == .resting)
            #expect(await model.log.count { $0 == .loadBegan } == 1)
            // Behind another app and back: now it is.
            runner.leftTheFront()
            runner.cameToFront()
            #expect(await model.log(of: 6).last == .loadBegan)
            #expect(runner.use.standing == .usable)
        }
    }

    @Test("short of memory in front: asked once more two seconds on, and only once")
    func secondLook() async {
        await ending {
            memory.value = ModelUse.loadFloor - 1
            runner.settings(isChosen: true, isOnThePhone: true)
            runner.cameToFront()
            #expect(runner.use.trouble == .memoryShort)
            #expect(made.value == 0)
            // The phone still has not counted what was given back.
            await clock.pass(ModelRunner.secondLook)
            await said.heard("looked again")
            #expect(made.value == 0)
            await pause()
            #expect(await clock.asleep.isEmpty)
            // The next time it is in front there is room, at the second look.
            runner.leftTheFront()
            runner.cameToFront()
            memory.value = ModelUse.loadFloor
            await clock.pass(ModelRunner.secondLook)
            await said.heard("looked again", times: 2)
            #expect(await model.log(of: 1) == [.loadBegan])
            #expect(runner.use.trouble == nil)
        }
    }

    @Test("the app leaves before the second look: nothing is loaded behind another app")
    func secondLookNotBehind() async {
        await ending {
            await clock.returnWhenCancelled()
            memory.value = ModelUse.loadFloor - 1
            runner.settings(isChosen: true, isOnThePhone: true)
            runner.cameToFront()
            memory.value = ModelUse.loadFloor
            runner.leftTheFront()
            await pause()
            #expect(made.value == 0)
            #expect(said.count("looked again") == 0)
        }
    }
}
