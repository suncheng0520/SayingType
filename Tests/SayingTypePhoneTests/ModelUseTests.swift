import Foundation
import Testing

@testable import SayingTypePhone

@Suite("The model on the phone: when it is held, and who writes a sentence")
struct ModelUseTests {

    typealias Effect = ModelUse.Effect

    /// What the phone says is left to the app with nothing loaded, and with the model.
    private let plenty = 3200
    private let withModel = 2200

    /// Chosen, on the phone, the app in front, and its first load asked for.
    private func held() -> ModelUse {
        var use = ModelUse()
        #expect(use.settings(isChosen: true, isOnThePhone: true, memoryLeft: plenty).isEmpty)
        #expect(use.cameToFront(memoryLeft: plenty) == [.load(1)])
        return use
    }

    /// The same with the load finished.
    private func loaded() -> ModelUse {
        var use = held()
        use.loaded(1)
        #expect(use.isLoaded)
        return use
    }

    /// The same with a sentence of ten seconds given to the model.
    private func decoding() -> ModelUse {
        var use = loaded()
        #expect(use.recordingBegan(memoryLeft: withModel).isEmpty)
        #expect(use.plan(seconds: 10, memoryLeft: withModel) == .model(deadline: 2.5))
        use.asked()
        return use
    }

    // MARK: - Somebody who never chose it

    @Test("not chosen: nothing is ever loaded, and every sentence is the built-in one's")
    func neverChosen() {
        var use = ModelUse()
        var effects = use.settings(isChosen: false, isOnThePhone: false, memoryLeft: plenty)
        effects += use.cameToFront(memoryLeft: plenty)
        effects += use.windowWentUp(memoryLeft: plenty)
        effects += use.recordingBegan(memoryLeft: plenty)
        effects += use.leftTheFront()
        effects += use.memoryWarning()
        effects += use.windowWentDown()
        effects += use.cameToFront(memoryLeft: plenty)
        #expect(effects.isEmpty)
        #expect(use.trouble == nil)
        let plan = use.plan(seconds: 5, memoryLeft: plenty)
        #expect(plan == .builtIn(.notChosen))
        // Nothing is said of it, and a keyboard waits as it always has.
        #expect(!SentencePlan.Why.notChosen.isSaid)
        #expect(ModelUse.longestWait(for: plan) == nil)
    }

    @Test("there on the phone and not chosen is the same")
    func thereAndNotChosen() {
        var use = ModelUse()
        #expect(use.settings(isChosen: false, isOnThePhone: true, memoryLeft: plenty).isEmpty)
        #expect(use.cameToFront(memoryLeft: plenty).isEmpty)
        #expect(use.plan(seconds: 5, memoryLeft: plenty) == .builtIn(.notChosen))
    }

    @Test("chosen and not on the phone: nothing is loaded, and the sentence says why")
    func chosenAndMissing() {
        var use = ModelUse()
        #expect(use.settings(isChosen: true, isOnThePhone: false, memoryLeft: plenty).isEmpty)
        #expect(use.cameToFront(memoryLeft: plenty).isEmpty)
        #expect(use.recordingBegan(memoryLeft: plenty).isEmpty)
        #expect(use.plan(seconds: 5, memoryLeft: plenty) == .builtIn(.notOnThePhone))
        #expect(SentencePlan.Why.notOnThePhone.isSaid)
    }

    // MARK: - When it is loaded

    @Test("chosen: it is loaded when the app comes to the front")
    func loadedInFront() {
        var use = ModelUse()
        #expect(use.settings(isChosen: true, isOnThePhone: true, memoryLeft: plenty).isEmpty)
        #expect(use.cameToFront(memoryLeft: plenty) == [.load(1)])
        #expect(use.isHeld)
        #expect(!use.isLoaded)
        // And once is enough.
        #expect(use.cameToFront(memoryLeft: plenty).isEmpty)
        #expect(use.windowWentUp(memoryLeft: plenty).isEmpty)
        #expect(use.recordingBegan(memoryLeft: plenty).isEmpty)
    }

    @Test("chosen in the sheet, with the app in front: it is loaded then")
    func loadedWhenChosen() {
        var use = ModelUse()
        #expect(use.settings(isChosen: false, isOnThePhone: true, memoryLeft: plenty).isEmpty)
        #expect(use.cameToFront(memoryLeft: plenty).isEmpty)
        #expect(
            use.settings(isChosen: true, isOnThePhone: true, memoryLeft: plenty) == [.load(1)])
    }

    @Test("behind another app it is loaded when the window goes up, and not before")
    func loadedBehindTheWindow() {
        var use = ModelUse()
        #expect(use.settings(isChosen: true, isOnThePhone: true, memoryLeft: plenty).isEmpty)
        #expect(use.recordingBegan(memoryLeft: plenty).isEmpty)
        #expect(use.plan(seconds: 5, memoryLeft: plenty) == .builtIn(.behindNoWindow))
        #expect(use.windowWentUp(memoryLeft: plenty) == [.load(1)])
    }

    @Test("let go by a memory warning, it is loaded again when the next recording begins")
    func loadedAtARecording() {
        var use = loaded()
        #expect(use.memoryWarning() == [.letGo])
        #expect(!use.isHeld)
        #expect(use.plan(seconds: 5, memoryLeft: plenty) == .builtIn(.notLoaded))
        #expect(use.recordingBegan(memoryLeft: plenty) == [.load(2)])
        #expect(use.plan(seconds: 5, memoryLeft: plenty) == .model(deadline: 2))
    }

    @Test("an answer about a load that was let go since is not believed")
    func staleLoad() {
        var use = held()
        #expect(use.memoryWarning() == [.letGo])
        use.loaded(1)
        #expect(!use.isLoaded)
        #expect(use.loadFailed(1).isEmpty)
        #expect(use.standing == .usable)
        #expect(use.recordingBegan(memoryLeft: plenty) == [.load(2)])
        use.loaded(1)
        #expect(!use.isLoaded)
        use.loaded(2)
        #expect(use.isLoaded)
    }

    // MARK: - The memory it gave back is not counted on

    @Test("let go and wanted again before the phone has the memory back: not loaded yet")
    func notLoadedOverItself() {
        var use = loaded()
        #expect(use.leftTheFront() == [.letGo])
        // The gigabyte is still in the phone's count of the app.
        #expect(use.cameToFront(memoryLeft: withModel).isEmpty)
        #expect(!use.isHeld)
        #expect(use.trouble == .memoryShort)
        #expect(use.plan(seconds: 5, memoryLeft: withModel) == .builtIn(.memoryShort))
        // Asked again at the next thing that wants it, when the phone says there is room.
        #expect(use.recordingBegan(memoryLeft: plenty) == [.load(2)])
        #expect(use.trouble == nil)
    }

    @Test("the model is loaded at the floor for it, not under, and when the phone does not say")
    func loadFloor() {
        let cases: [(Int?, Bool)] = [(2599, false), (2600, true), (nil, true), (0, false)]
        for (left, loads) in cases {
            var use = ModelUse()
            _ = use.settings(isChosen: true, isOnThePhone: true, memoryLeft: left)
            #expect(use.cameToFront(memoryLeft: left) == (loads ? [.load(1)] : []))
        }
    }

    @Test("a phone that never has the room never loads it, and every sentence says why")
    func neverRoom() {
        var use = ModelUse()
        var effects = use.settings(isChosen: true, isOnThePhone: true, memoryLeft: 1800)
        effects += use.cameToFront(memoryLeft: 1800)
        effects += use.windowWentUp(memoryLeft: 1800)
        effects += use.recordingBegan(memoryLeft: 1800)
        #expect(effects.isEmpty)
        #expect(use.plan(seconds: 5, memoryLeft: 1800) == .builtIn(.memoryShort))
    }

    // MARK: - When it is let go

    @Test("kept behind another app while the window stands, let go when it is asked to go")
    func letGoWithTheWindow() {
        var use = loaded()
        #expect(use.windowWentUp(memoryLeft: withModel).isEmpty)
        #expect(use.leftTheFront().isEmpty)
        #expect(use.isHeld)
        #expect(use.plan(seconds: 5, memoryLeft: withModel) == .model(deadline: 2))
        #expect(use.windowWentDown() == [.letGo])
        #expect(use.plan(seconds: 5, memoryLeft: plenty) == .builtIn(.behindNoWindow))
        // Asked to go and then gone is said twice, and the second changes nothing.
        #expect(use.windowWentDown().isEmpty)
    }

    @Test("leaving the front with no window up lets it go, and coming back loads it again")
    func letGoLeaving() {
        var use = loaded()
        #expect(use.leftTheFront() == [.letGo])
        #expect(use.recordingBegan(memoryLeft: plenty).isEmpty)
        #expect(use.cameToFront(memoryLeft: plenty) == [.load(2)])
    }

    @Test("the window going while the app is in front changes nothing")
    func windowGoesInFront() {
        var use = loaded()
        #expect(use.windowWentUp(memoryLeft: withModel).isEmpty)
        #expect(use.windowWentDown().isEmpty)
        #expect(use.isHeld)
    }

    @Test("choosing the built-in recogniser again, or the files going, lets it go")
    func letGoUnchosen() {
        var use = loaded()
        #expect(use.settings(isChosen: false, isOnThePhone: true, memoryLeft: nil) == [.letGo])
        #expect(use.settings(isChosen: false, isOnThePhone: true, memoryLeft: nil).isEmpty)
        var other = loaded()
        #expect(other.settings(isChosen: true, isOnThePhone: false, memoryLeft: nil) == [.letGo])
        #expect(other.plan(seconds: 5, memoryLeft: plenty) == .builtIn(.notOnThePhone))
    }

    @Test("a memory warning during a decode lets it go, and the answer is still taken")
    func warningWhileDecoding() {
        var use = decoding()
        #expect(use.memoryWarning() == [.letGo])
        #expect(use.isAsked)
        do {
            let isTheSentence = use.answered()
            #expect(isTheSentence)
        }
        #expect(!use.isAsked)
        #expect(use.standing == .usable)
        #expect(use.trouble == nil)
    }

    @Test("let go while a sentence only waits for the load: it is handed over at once")
    func warningWhileWaiting() {
        var use = held()
        use.asked()
        #expect(use.memoryWarning() == [.handOver(.memoryShort), .letGo])
        #expect(!use.isAsked)
        #expect(!use.isCallingOff)
        #expect(use.trouble == .memoryShort)
        // Its time running out afterwards is nothing, and nothing is held against it.
        #expect(use.timeUp().isEmpty)
        #expect(use.standing == .usable)
        #expect(use.recordingBegan(memoryLeft: plenty) == [.load(2)])

        // The person went back to the built-in recogniser: there is nothing to be told.
        var other = held()
        other.asked()
        #expect(
            other.settings(isChosen: false, isOnThePhone: true, memoryLeft: plenty)
                == [.handOver(.notChosen), .letGo])
        #expect(other.trouble == nil)
    }

    @Test("let go during a decode that then runs over: it is late, and not still loading")
    func warningThenLate() {
        var use = decoding()
        #expect(use.memoryWarning() == [.letGo])
        #expect(use.timeUp() == [.handOver(.late)])
        #expect(use.isCallingOff)
    }

    // MARK: - Who writes a sentence

    @Test(
        "the model has a second and a half and a tenth of the recording",
        arguments: [(0.0, 1.5), (5.9, 2.09), (20.3, 3.53), (59.5, 7.45), (120, 13.5), (-3, 1.5)])
    func deadline(seconds: Double, expected: Double) {
        #expect(abs(ModelUse.deadline(forSeconds: seconds) - expected) < 0.000_1)
    }

    @Test("a sentence that ends while it is still loading is the model's, in the same time")
    func planWhileLoading() {
        let use = held()
        #expect(use.plan(seconds: 10, memoryLeft: plenty) == .model(deadline: 2.5))
    }

    @Test("too little memory left: the built-in recogniser; at the floor or unknown, the model")
    func memory() {
        let use = loaded()
        #expect(use.plan(seconds: 10, memoryLeft: 1499) == .builtIn(.memoryShort))
        #expect(use.plan(seconds: 10, memoryLeft: 1500) == .model(deadline: 2.5))
        #expect(use.plan(seconds: 10, memoryLeft: nil) == .model(deadline: 2.5))
        #expect(use.plan(seconds: 10, memoryLeft: 0) == .builtIn(.memoryShort))
    }

    // MARK: - The keyboard's wait

    @Test("a keyboard is told the model's time and the built-in one's after, 30 s at most")
    func keyboardWait() {
        #expect(ModelUse.longestWait(for: .model(deadline: 2.5)) == 8.5)
        #expect(ModelUse.longestWait(for: .model(deadline: 13.5)) == 19.5)
        #expect(ModelUse.longestWait(for: .model(deadline: 40)) == 30)
        for why in SentencePlan.Why.allCases {
            #expect(ModelUse.longestWait(for: .builtIn(why)) == nil)
        }
    }

    @Test("every recording the app makes fits: the whole wait is never cut short by the cap")
    func everyRecordingFits() {
        for tenths in 0...Int(PhoneDictation.usualLimit * 10) {
            let seconds = Double(tenths) / 10
            let deadline = ModelUse.deadline(forSeconds: seconds)
            let wait = ModelUse.longestWait(for: .model(deadline: deadline))
            #expect(wait == deadline + KeyDictation.longestSentence)
        }
        // Two minutes: 13.5 s for the model and six for the built-in recogniser after it.
        let longest = ModelUse.deadline(forSeconds: PhoneDictation.usualLimit)
        #expect(ModelUse.longestWait(for: .model(deadline: longest)) == 19.5)
        #expect(19.5 < KeyDictation.longestWait)
    }

    // MARK: - An answer in time

    @Test("an answer in time is the sentence, and leaves everything as it was")
    func answered() {
        var use = decoding()
        do {
            let isTheSentence = use.answered()
            #expect(isTheSentence)
        }
        #expect(!use.isAsked)
        #expect(use.isHeld)
        #expect(use.trouble == nil)
        #expect(use.plan(seconds: 10, memoryLeft: withModel) == .model(deadline: 2.5))
        // Said twice, the second is not a sentence.
        do {
            let isTheSentence = use.answered()
            #expect(!isTheSentence)
        }
    }

    // MARK: - It refuses

    @Test("it throws: the sentence is handed over, the model is let go and rests")
    func refusal() {
        var use = decoding()
        #expect(use.refused() == [.handOver(.refused), .letGo])
        #expect(use.standing == .resting)
        #expect(use.trouble == .refused)
        #expect(!use.isAsked)
        #expect(use.plan(seconds: 10, memoryLeft: plenty) == .builtIn(.resting))
        // Nothing that happens with the app in front all along loads it again.
        #expect(use.recordingBegan(memoryLeft: plenty).isEmpty)
        #expect(use.windowWentUp(memoryLeft: plenty).isEmpty)
        #expect(use.leftTheFront().isEmpty)
        // Coming to the front does.
        #expect(use.cameToFront(memoryLeft: plenty) == [.load(2)])
        #expect(use.standing == .usable)
        // What went wrong is still said until it has written a sentence.
        #expect(use.trouble == .refused)
        use.loaded(2)
        use.asked()
        do {
            let isTheSentence = use.answered()
            #expect(isTheSentence)
        }
        #expect(use.trouble == nil)
    }

    @Test("it will not load: it rests, and a sentence that waited is the built-in one's")
    func loadFails() {
        var use = held()
        #expect(use.recordingBegan(memoryLeft: plenty).isEmpty)
        #expect(use.plan(seconds: 10, memoryLeft: plenty) == .model(deadline: 2.5))
        use.asked()
        #expect(use.loadFailed(1) == [.handOver(.wouldNotLoad), .letGo])
        #expect(!use.isAsked)
        #expect(use.standing == .resting)
        #expect(use.trouble == .wouldNotLoad)
        // Said by the sentence that waited as well as by the load: once is what counts.
        #expect(use.loadFailed(1).isEmpty)
        #expect(use.plan(seconds: 10, memoryLeft: plenty) == .builtIn(.resting))
        #expect(use.leftTheFront().isEmpty)
        #expect(use.cameToFront(memoryLeft: plenty) == [.load(2)])
    }

    @Test("resting, it is tried again when it is chosen anew or its files are put there anew")
    func chosenAnew() {
        for changed in [(chosen: false, there: true), (chosen: true, there: false)] {
            var use = decoding()
            #expect(use.refused() == [.handOver(.refused), .letGo])
            // Said again as it was, it goes on resting.
            #expect(use.settings(isChosen: true, isOnThePhone: true, memoryLeft: plenty).isEmpty)
            #expect(use.standing == .resting)
            #expect(
                use.settings(
                    isChosen: changed.chosen, isOnThePhone: changed.there, memoryLeft: plenty
                ).isEmpty)
            #expect(
                use.settings(isChosen: true, isOnThePhone: true, memoryLeft: plenty) == [.load(2)])
            #expect(use.standing == .usable)
        }
    }

    @Test("it will not load with no sentence waiting: it rests, and nothing is handed over")
    func loadFailsIdle() {
        var use = held()
        #expect(use.loadFailed(1) == [.letGo])
        #expect(use.standing == .resting)
    }

    // MARK: - It is slow

    @Test("time up while it is still loading: nothing is held against it, the load goes on")
    func timeUpLoading() {
        var use = held()
        use.asked()
        #expect(use.timeUp() == [.handOver(.notLoadedInTime)])
        #expect(!use.isCallingOff)
        #expect(!use.isAsked)
        #expect(use.isHeld)
        #expect(use.standing == .usable)
        #expect(use.trouble == .notLoadedInTime)
        use.loaded(1)
        #expect(use.plan(seconds: 10, memoryLeft: withModel) == .model(deadline: 2.5))
    }

    @Test("one sentence waits for a load: the next is the built-in one's, until it is there")
    func waitedForOnce() {
        var use = held()
        use.asked()
        #expect(use.timeUp() == [.handOver(.notLoadedInTime)])
        #expect(use.plan(seconds: 10, memoryLeft: plenty) == .builtIn(.notLoadedInTime))
        #expect(use.recordingBegan(memoryLeft: plenty).isEmpty)
        #expect(use.plan(seconds: 10, memoryLeft: plenty) == .builtIn(.notLoadedInTime))
        // Another load is waited for afresh.
        var other = use
        #expect(other.memoryWarning() == [.letGo])
        #expect(other.recordingBegan(memoryLeft: plenty) == [.load(2)])
        #expect(other.plan(seconds: 10, memoryLeft: plenty) == .model(deadline: 2.5))
        // And this one is used as soon as it is there.
        use.loaded(1)
        #expect(use.plan(seconds: 10, memoryLeft: withModel) == .model(deadline: 2.5))
    }

    @Test("loading over and over, time up every time, is never held against it")
    func timeUpLoadingRepeatedly() {
        var use = held()
        for take in 1...4 {
            use.asked()
            #expect(use.timeUp() == [.handOver(.notLoadedInTime)])
            #expect(use.memoryWarning() == [.letGo])
            #expect(use.recordingBegan(memoryLeft: plenty) == [.load(take + 1)])
            #expect(use.standing == .usable)
        }
    }

    @Test("a sentence that waited for the load, which then finished, is late, not loading")
    func timeUpAfterTheLoad() {
        var use = held()
        use.asked()
        use.loaded(1)
        #expect(use.timeUp() == [.handOver(.late)])
        #expect(use.isCallingOff)
    }

    @Test("time up in a decode: handed over and called off, and what it says after is no sentence")
    func lateOnce() {
        var use = decoding()
        #expect(use.timeUp() == [.handOver(.late)])
        #expect(use.isCallingOff)
        #expect(use.trouble == .late)
        // Said twice, the second is nothing: the sound is given to the built-in one once.
        #expect(use.timeUp().isEmpty)
        // It comes back with the sentence after all. It is not taken.
        do {
            let isTheSentence = use.answered()
            #expect(!isTheSentence)
        }
        #expect(!use.isCallingOff)
        #expect(use.standing == .usable)
        #expect(use.isHeld)
        #expect(use.trouble == .late)
        #expect(use.plan(seconds: 10, memoryLeft: withModel) == .model(deadline: 2.5))
    }

    @Test("called off and not yet back: the next sentence is not put behind it")
    func notAskedUntilItIsBack() {
        var use = decoding()
        #expect(use.timeUp() == [.handOver(.late)])
        #expect(use.recordingBegan(memoryLeft: withModel).isEmpty)
        #expect(use.plan(seconds: 10, memoryLeft: withModel) == .builtIn(.stillStopping))
        use.calledOff(answered: true)
        #expect(use.plan(seconds: 10, memoryLeft: withModel) == .model(deadline: 2.5))
    }

    @Test("called off and it never says so: given up, nothing let go, nothing asked of it again")
    func hung() {
        var use = decoding()
        #expect(use.timeUp() == [.handOver(.late)])
        use.calledOff(answered: false)
        #expect(use.standing == .givenUp)
        #expect(use.trouble == .givenUp)
        #expect(use.plan(seconds: 10, memoryLeft: plenty) == .builtIn(.givenUp))
        // Its memory cannot be given back without waiting for it, so nothing asks.
        var effects = use.memoryWarning()
        effects += use.leftTheFront()
        effects += use.windowWentDown()
        effects += use.cameToFront(memoryLeft: plenty)
        effects += use.recordingBegan(memoryLeft: plenty)
        effects += use.settings(isChosen: false, isOnThePhone: true, memoryLeft: plenty)
        effects += use.settings(isChosen: true, isOnThePhone: true, memoryLeft: plenty)
        // And if it comes back long after, with an answer or an error, nothing changes.
        do {
            let isTheSentence = use.answered()
            #expect(!isTheSentence)
        }
        effects += use.refused()
        #expect(effects.isEmpty)
        #expect(use.standing == .givenUp)
        #expect(use.trouble == .givenUp)
    }

    @Test("a second decode running goes over: given up at once, with nothing waited for")
    func lateTwice() {
        var use = decoding()
        #expect(use.timeUp() == [.handOver(.late)])
        use.calledOff(answered: true)
        use.asked()
        // The sentence is handed over all the same.
        #expect(use.timeUp() == [.handOver(.late)])
        #expect(!use.isCallingOff)
        #expect(use.standing == .givenUp)
        use.calledOff(answered: true)
        #expect(use.standing == .givenUp)
    }

    @Test("late, then in time, then late: two that are not running are not held against it")
    func lateThenInTime() {
        var use = decoding()
        #expect(use.timeUp() == [.handOver(.late)])
        use.calledOff(answered: true)
        use.asked()
        do {
            let isTheSentence = use.answered()
            #expect(isTheSentence)
        }
        use.asked()
        #expect(use.timeUp() == [.handOver(.late)])
        #expect(use.isCallingOff)
        #expect(use.standing == .usable)
    }

    @Test("called off, it throws: a refusal, and nothing more is handed over")
    func lateThenThrows() {
        var use = decoding()
        #expect(use.timeUp() == [.handOver(.late)])
        #expect(use.refused() == [.letGo])
        #expect(!use.isCallingOff)
        #expect(use.standing == .resting)
    }

    // MARK: - It loses its place

    @Test("the app leaves the front with no window while it decodes: handed over, then let go")
    func lostItsPlace() {
        var use = decoding()
        #expect(use.leftTheFront() == [.handOver(.lostItsPlace), .letGo])
        #expect(use.isCallingOff)
        #expect(use.trouble == .lostItsPlace)
        use.calledOff(answered: true)
        #expect(use.standing == .usable)
        #expect(use.cameToFront(memoryLeft: plenty) == [.load(2)])
    }

    @Test("the window goes while it decodes behind another app: the same")
    func windowGoesWhileDecoding() {
        var use = loaded()
        _ = use.windowWentUp(memoryLeft: withModel)
        _ = use.leftTheFront()
        use.asked()
        #expect(use.windowWentDown() == [.handOver(.lostItsPlace), .letGo])
    }

    @Test("what it says after losing its place is no sentence: the built-in recogniser has it")
    func answeredAfterLosingItsPlace() {
        var use = decoding()
        _ = use.leftTheFront()
        do {
            let isTheSentence = use.answered()
            #expect(!isTheSentence)
        }
        #expect(!use.isCallingOff)
        // The calling-off answered afterwards is nothing.
        use.calledOff(answered: false)
        #expect(use.standing == .usable)
    }

    @Test("it loses its place and never says it stopped: given up")
    func lostItsPlaceAndHung() {
        var use = decoding()
        _ = use.leftTheFront()
        use.calledOff(answered: false)
        #expect(use.standing == .givenUp)
        #expect(use.cameToFront(memoryLeft: plenty).isEmpty)
    }

    @Test("a sentence that was only waiting for the load has nothing to call off but its wait")
    func lostItsPlaceWhileLoading() {
        var use = held()
        use.asked()
        #expect(use.leftTheFront() == [.handOver(.lostItsPlace), .letGo])
        #expect(!use.isCallingOff)
        #expect(!use.isAsked)
        // Whether that load then finishes or fails, it is no longer the one in force.
        use.loaded(1)
        #expect(!use.isLoaded)
        #expect(use.loadFailed(1).isEmpty)
        #expect(use.standing == .usable)
    }

    // MARK: - One writer, in every order

    /// Everything that can happen while a sentence is the model's.
    private enum Event: CaseIterable {
        case answered, refused, timeUp, loaded, loadFailed, leftTheFront, cameToFront
        case windowWentUp, windowWentDown, memoryWarning, stopped, neverStopped
        case unchosen, chosen
    }

    /// What became of one sentence, counted as the events are applied.
    private struct Tally {
        var taken = 0
        var handedOver = 0
    }

    private func apply(_ event: Event, to use: inout ModelUse, tally: inout Tally) -> [Effect] {
        let effects: [Effect]
        switch event {
        case .answered:
            if use.answered() { tally.taken += 1 }
            effects = []
        case .refused: effects = use.refused()
        case .timeUp: effects = use.timeUp()
        case .loaded:
            use.loaded(use.take)
            effects = []
        case .loadFailed: effects = use.loadFailed(use.take)
        case .leftTheFront: effects = use.leftTheFront()
        case .cameToFront: effects = use.cameToFront(memoryLeft: plenty)
        case .windowWentUp: effects = use.windowWentUp(memoryLeft: plenty)
        case .windowWentDown: effects = use.windowWentDown()
        case .memoryWarning: effects = use.memoryWarning()
        case .stopped:
            use.calledOff(answered: true)
            effects = []
        case .neverStopped:
            use.calledOff(answered: false)
            effects = []
        case .unchosen:
            effects = use.settings(isChosen: false, isOnThePhone: true, memoryLeft: plenty)
        case .chosen:
            effects = use.settings(isChosen: true, isOnThePhone: true, memoryLeft: plenty)
        }
        for case .handOver in effects { tally.handedOver += 1 }
        return effects
    }

    /// What must hold after every event, whatever came before it. Nil when it does.
    private func fault(in use: ModelUse, tally: Tally, effects: [Effect], wasGivenUp: Bool)
        -> String?
    {
        // The sentence is the model's, or it was taken, or it was handed over: one of
        // the three, and never two.
        let owners = (use.isAsked ? 1 : 0) + tally.taken + tally.handedOver
        if owners != 1 { return "the sentence has \(owners) writers" }
        if use.isAsked, use.isCallingOff { return "asked and called off at once" }
        if use.standing == .givenUp, use.isCallingOff { return "given up and still waited for" }
        if wasGivenUp {
            if use.standing != .givenUp { return "given up, and asked again" }
            if !effects.isEmpty { return "given up, and \(effects) asked of it" }
        }
        for case .load in effects {
            if !(use.isChosen && use.isOnThePhone && use.hasItsPlace) {
                return "loaded where it cannot be used"
            }
            if use.standing != .usable { return "loaded while \(use.standing)" }
        }
        if use.isCallingOff, use.plan(seconds: 10, memoryLeft: plenty) != .builtIn(.stillStopping),
            use.isChosen, use.hasItsPlace, use.isHeld
        {
            return "a sentence would be put behind a decode that has not stopped"
        }
        return nil
    }

    @Test(
        "every order of events, five deep: the sentence has one writer, never two and never none",
        arguments: [false, true])
    func oneWriter(modelIsLoaded: Bool) {
        var start = modelIsLoaded ? loaded() : held()
        guard case .model = start.plan(seconds: 10, memoryLeft: plenty) else {
            Issue.record("the model was not to write the sentence to begin with")
            return
        }
        start.asked()

        var orders = 0
        var faults: [String] = []
        func go(_ use: ModelUse, _ tally: Tally, _ path: [Event]) {
            guard path.count < 5, faults.count < 5 else { return }
            for event in Event.allCases {
                var use = use
                var tally = tally
                let wasGivenUp = use.standing == .givenUp
                let effects = apply(event, to: &use, tally: &tally)
                orders += 1
                if let fault = fault(
                    in: use, tally: tally, effects: effects, wasGivenUp: wasGivenUp)
                {
                    faults.append("\(path + [event]): \(fault)")
                    continue
                }
                go(use, tally, path + [event])
            }
        }
        go(start, Tally(), [])
        #expect(faults.isEmpty, "\(faults)")
        // 14 + 14² + … + 14⁵, so that a walk cut short would be found out.
        #expect(orders == 579_194)
    }

    // MARK: - Kinds

    @Test("every reason has a name of its own for the log: letters, and no word that was said")
    func kinds() {
        let names = SentencePlan.Why.allCases.map(\.rawValue)
        #expect(Set(names).count == names.count)
        #expect(names.allSatisfy { $0.allSatisfy { $0.isASCII && $0.isLetter } })
        #expect(SentencePlan.Why.allCases.filter { !$0.isSaid } == [.notChosen])
    }
}
