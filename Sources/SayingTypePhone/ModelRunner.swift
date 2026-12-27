import Foundation

/// The model a person may choose in place of the built-in recogniser, as the phone app
/// asks it: loaded, asked for a sentence, let go.
///
/// The engine is behind this so that what is done with it, and in what order, can be
/// tested with something scripted in its place, and so that a simulator, where the real
/// one does not run, can stand something in for it.
public protocol ChosenModel: Sendable {
    /// Loads what is on the phone. Never fetches anything.
    func load() async throws
    /// Gives the model's memory back.
    func letGo() async
    /// What was said in this sound, or nil when nothing was. Throws `CancellationError`
    /// when the task it runs in is cancelled, and anything else when it cannot write.
    func write(_ samples: [Float]) async throws -> String?
}

/// Carries out what `ModelUse` decides: the one place the model is made, loaded, asked
/// and let go, and where a sentence waits to hear who writes it.
///
/// `ModelUse` is a value and says what should happen. This is what happens: tasks, two
/// timers and a wait, which is where an order can go wrong that no value shows. So it
/// keeps to these, and a test holds each with a scripted model and a scripted clock.
///
/// **The model is made at the first load and never before.** Nobody who has not chosen
/// it, with its files on the phone, has one made: `ModelUse` asks for no load until
/// then, and `make` is called from the one place that carries a load out.
///
/// **Everything asked of the model goes through one chain, in the order it was
/// decided.** Each piece of work begins when the one before it has ended. Tasks started
/// side by side have no promised order, and a load that overtook a letting go would
/// return at once, as loaded, for a model that is then let go.
///
/// **An attempt at a sentence says how it ended once, or not at all.** One that was
/// handed over with nothing to stop, because it was still waiting for the load or the
/// model was given up, says nothing afterwards: by the time it ends, the next sentence
/// may be the model's, and its word would be taken for that one. A cancellation is
/// never a refusal.
///
/// **A timer whose wait is over is cancelled, and looks again after its sleep.** Time
/// being up and a calling off that got no answer are said to `ModelUse` without a
/// number, so a stale one would land on the sentence after.
///
/// **A load is marked while it is under way, where the app has its place.** `markLoad`
/// is told so before the load can begin, and told the opposite when the last load asked
/// for has ended, whichever way. What it keeps is found at the next launch
/// (`PhoneSettings.takeBack`): a load that was the app's end is not begun again by
/// itself, or the app would end at every opening. Behind another app with no window the
/// mark is taken away, since an app the phone suspends there and later ends has not
/// crashed; it is put back if the app returns with a load still under way.
@MainActor
public final class ModelRunner {

    /// What became of a sentence.
    public enum Outcome: Equatable, Sendable {
        /// The model wrote it.
        case wrote(String)
        /// The model heard nothing in it, and that is its answer.
        case silence
        /// The built-in recogniser writes it, from the same sound, for this reason.
        case builtIn(SentencePlan.Why)
    }

    /// What happened, for the log: kinds and figures, never a word that was said.
    public enum Event: Sendable {
        /// The model was made. Never said for somebody who has not chosen it.
        case made
        case loading(Int)
        case loaded(Int, seconds: TimeInterval)
        case wouldNotLoad(Int, any Error)
        case letGo
        /// A sentence is the model's, which has this long.
        case asked(deadline: TimeInterval)
        case answered(seconds: TimeInterval, silence: Bool)
        case handedOver(SentencePlan.Why)
        case refused(any Error)
        /// An attempt that was called off said that it stopped.
        case stopped(seconds: TimeInterval)
        /// One that was called off did not, and the model is not asked again.
        case givenUp
        /// Memory was short when the app came to the front, and it was asked again.
        case lookedAgain
    }

    /// How long after memory was found short, with the app in front, it is asked once
    /// more. What a model gave back is counted late, and a person who leaves and comes
    /// straight back would otherwise be told the phone is short of memory.
    public static let secondLook: TimeInterval = 2
    /// How long whoever wants the model out of the way waits for it, in seconds: twice
    /// what a load took on the phone, which is the longest thing that ends.
    public static let longestToSettle: TimeInterval = 10

    /// Where things stand, for a screen to show.
    public private(set) var use = ModelUse()
    /// Something in `use` changed.
    public var onChange: () -> Void = {}
    public var onEvent: (Event) -> Void = { _ in }

    private let make: @MainActor () -> any ChosenModel
    private let memoryLeft: @MainActor () -> Int?
    private let markLoad: @MainActor (Bool) -> Void
    private let sleep: @Sendable (TimeInterval) async throws -> Void
    private let uptime: @Sendable () -> TimeInterval

    private var model: (any ChosenModel)?
    /// The last piece of work asked of the model. The next begins when it has ended.
    private var chain: Task<Void, Never>?
    /// Loads asked for that have not ended.
    private var loadsUnderWay = 0
    /// What `markLoad` was last told.
    private var isMarked = false
    /// Attempts at a sentence, counted.
    private var attempts = 0
    /// The attempt whose word is still taken.
    private var reporting: Int?
    private var attempt: Task<String?, any Error>?
    private var waiting: CheckedContinuation<Outcome, Never>?
    private var deadline: Task<Void, Never>?
    private var callingOff: Task<Void, Never>?
    private var again: Task<Void, Never>?

    /// - Parameters:
    ///   - make: makes the model. Called once, when the first load is carried out.
    ///   - memoryLeft: megabytes the phone still allows the app, asked at that moment,
    ///     or nil when nothing says.
    ///   - markLoad: told `true` before a load can begin and `false` when none is under
    ///     way any more, or the app has lost its place. Never called for somebody who
    ///     has no load asked for.
    ///   - sleep: waits this many seconds, or throws when its task is cancelled.
    ///   - uptime: seconds on a clock that does not go back, for the log's figures.
    public init(
        make: @escaping @MainActor () -> any ChosenModel,
        memoryLeft: @escaping @MainActor () -> Int? = { nil },
        markLoad: @escaping @MainActor (Bool) -> Void = { _ in },
        sleep: @escaping @Sendable (TimeInterval) async throws -> Void = {
            try await Task.sleep(for: .seconds($0))
        },
        uptime: @escaping @Sendable () -> TimeInterval = { ProcessInfo.processInfo.systemUptime }
    ) {
        self.make = make
        self.memoryLeft = memoryLeft
        self.markLoad = markLoad
        self.sleep = sleep
        self.uptime = uptime
    }

    // MARK: - What a person chose, and where the app is

    /// What was chosen and whether the files are there: at launch, and whenever either
    /// changes.
    public func settings(isChosen: Bool, isOnThePhone: Bool) {
        carry(
            use.settings(
                isChosen: isChosen, isOnThePhone: isOnThePhone, memoryLeft: memoryLeft()))
        lookAgainIfShort()
    }

    /// The app is on the screen. Not for the moments between, when the system asks
    /// something or the app switcher is up.
    ///
    /// Said of an app that is in front already, it changes nothing. The phone says
    /// "active" again after every such moment, and that is not the app being next on
    /// the screen, which is what a model that is resting waits for.
    public func cameToFront() {
        guard !use.isInFront else { return }
        carry(use.cameToFront(memoryLeft: memoryLeft()))
        mark()
        lookAgainIfShort()
    }

    /// The app is behind another, or the phone is locked.
    public func leftTheFront() {
        again?.cancel()
        again = nil
        carry(use.leftTheFront())
        mark()
    }

    /// The small window is up, or was asked to go and stays because a sentence began.
    public func windowWentUp() {
        carry(use.windowWentUp(memoryLeft: memoryLeft()))
        mark()
    }

    /// The small window was asked to go, or has gone, whichever is heard of first.
    public func windowWentDown() {
        carry(use.windowWentDown())
        mark()
    }

    public func memoryWarning() {
        carry(use.memoryWarning())
    }

    public func recordingBegan() {
        carry(use.recordingBegan(memoryLeft: memoryLeft()))
    }

    /// Waits until everything asked of the model so far has been carried out: a load has
    /// ended, a model that was to be let go has been. **And never for good.** A decode
    /// that hangs does not end, and nothing asked after it begins, so this waits
    /// `longestToSettle` at the most, and not at all for a model that was given up.
    ///
    /// - Returns: whether all of it was carried out.
    public func settled() async -> Bool {
        guard use.standing != .givenUp else { return false }
        return await withCheckedContinuation { continuation in
            let answer = FirstAnswer(continuation)
            let limit = Task {
                try? await self.sleep(Self.longestToSettle)
                answer.give(false)
            }
            Task {
                while let last = self.chain {
                    await last.value
                    if self.chain == last { break }
                }
                limit.cancel()
                answer.give(true)
            }
        }
    }

    /// Hands one answer to whoever waits, the first that is given.
    @MainActor
    private final class FirstAnswer {
        private var waiting: CheckedContinuation<Bool, Never>?
        init(_ waiting: CheckedContinuation<Bool, Never>) { self.waiting = waiting }

        func give(_ answer: Bool) {
            waiting?.resume(returning: answer)
            waiting = nil
        }
    }

    // MARK: - A sentence

    /// Who would write a recording of this length that ended now. Changes nothing.
    public func plan(seconds: TimeInterval) -> SentencePlan {
        // The engine does one thing at a time: a second sentence would wait behind the
        // first. Nothing in the app asks for two at once.
        guard !use.isAsked else { return .builtIn(.stillStopping) }
        return use.plan(seconds: seconds, memoryLeft: memoryLeft())
    }

    /// Asks for a sentence, and waits until it is known who writes it.
    ///
    /// It returns once: with what the model wrote, with its silence, or with the reason
    /// the built-in recogniser is to write it. After the last, nothing the model says of
    /// this sentence is taken.
    public func write(_ samples: [Float], seconds: TimeInterval) async -> Outcome {
        let plan = plan(seconds: seconds)
        guard case .model(let time) = plan, let model else {
            if case .builtIn(let why) = plan { return .builtIn(why) }
            return .builtIn(.notLoaded)
        }
        use.asked()
        attempts += 1
        let mine = attempts
        reporting = mine
        let began = uptime()
        onEvent(.asked(deadline: time))
        onChange()
        return await withCheckedContinuation { continuation in
            // All of it before anything can answer: nothing below runs until this
            // returns, because all of it runs here, on the main actor.
            waiting = continuation
            let before = chain
            let attempt = Task { () throws -> String? in
                // A load still under way is waited for here, inside the sentence's time.
                await before?.value
                try Task.checkCancellation()
                return try await model.write(samples)
            }
            self.attempt = attempt
            chain = Task {
                let result = await attempt.result
                self.heard(result, from: mine, began: began)
            }
            deadline = Task {
                try? await self.sleep(time)
                guard !Task.isCancelled, self.reporting == mine, self.use.isAsked else { return }
                self.carry(self.use.timeUp())
            }
        }
    }

    /// An attempt ended.
    private func heard(_ result: Result<String?, any Error>, from number: Int, began: TimeInterval)
    {
        // Handed over with nothing to stop, or given up: its word is not wanted.
        guard reporting == number else { return }
        reporting = nil
        attempt = nil
        callingOff?.cancel()
        callingOff = nil
        let seconds = uptime() - began
        switch result {
        case .success(let text):
            if use.answered() {
                onEvent(.answered(seconds: seconds, silence: text == nil))
                resolve(text.map(Outcome.wrote) ?? .silence)
            } else {
                // Handed over first: this is only the model saying that it has stopped.
                onEvent(.stopped(seconds: seconds))
            }
        case .failure(let error) where error is CancellationError:
            if use.isAsked {
                // Nobody here called it off, and the sentence is still the model's. It
                // will not be written by waiting: its time is counted as up, now.
                carry(use.timeUp())
            }
            use.calledOff(answered: true)
            onEvent(.stopped(seconds: seconds))
        case .failure(let error):
            onEvent(.refused(error))
            carry(use.refused())
        }
        onChange()
    }

    /// The sentence in hand has its writer.
    private func resolve(_ outcome: Outcome) {
        deadline?.cancel()
        deadline = nil
        waiting?.resume(returning: outcome)
        waiting = nil
    }

    // MARK: - What `ModelUse` asks for

    private func carry(_ effects: [ModelUse.Effect]) {
        for effect in effects {
            switch effect {
            case .load(let take):
                // Before the load can begin, and before a model is so much as made: if
                // this is the app's end, the next launch finds the mark.
                loadsUnderWay += 1
                mark()
                let model = self.model ?? made()
                let before = chain
                onEvent(.loading(take))
                chain = Task {
                    await before?.value
                    let began = self.uptime()
                    let failure: (any Error)?
                    do {
                        try await model.load()
                        failure = nil
                    } catch {
                        failure = error
                    }
                    // It ended, either way, and the app is still here.
                    self.loadsUnderWay -= 1
                    self.mark()
                    if let failure {
                        self.onEvent(.wouldNotLoad(take, failure))
                        self.carry(self.use.loadFailed(take))
                    } else {
                        self.use.loaded(take)
                        self.onEvent(.loaded(take, seconds: self.uptime() - began))
                    }
                    self.onChange()
                }
            case .letGo:
                guard let model else { continue }
                let before = chain
                chain = Task {
                    await before?.value
                    await model.letGo()
                    self.onEvent(.letGo)
                }
            case .handOver(let why):
                attempt?.cancel()
                attempt = nil
                if use.isCallingOff, let number = reporting {
                    giveTimeToStop(number)
                } else {
                    reporting = nil
                }
                onEvent(.handedOver(why))
                resolve(.builtIn(why))
            }
        }
        onChange()
    }

    /// Keeps the mark as it should be: there while a load is under way and the app has
    /// its place, and not otherwise. Says so only when that changes.
    private func mark() {
        let should = loadsUnderWay > 0 && use.hasItsPlace
        guard should != isMarked else { return }
        isMarked = should
        markLoad(should)
    }

    /// The one place a model is made.
    private func made() -> any ChosenModel {
        let model = make()
        self.model = model
        onEvent(.made)
        return model
    }

    /// An attempt was called off: it has `ModelUse.longestCallingOff` to say so.
    private func giveTimeToStop(_ number: Int) {
        callingOff?.cancel()
        callingOff = Task {
            try? await self.sleep(ModelUse.longestCallingOff)
            guard !Task.isCancelled, self.reporting == number else { return }
            self.reporting = nil
            self.callingOff = nil
            self.use.calledOff(answered: false)
            self.onEvent(.givenUp)
            self.onChange()
        }
    }

    /// Short of memory with the app in front: asked once more, a little later.
    private func lookAgainIfShort() {
        guard use.isInFront, use.trouble == .memoryShort, !use.isHeld, again == nil else {
            return
        }
        again = Task {
            try? await self.sleep(Self.secondLook)
            guard !Task.isCancelled else { return }
            self.again = nil
            guard self.use.isInFront, !self.use.isHeld else { return }
            self.onEvent(.lookedAgain)
            self.carry(self.use.cameToFront(memoryLeft: self.memoryLeft()))
        }
    }
}
