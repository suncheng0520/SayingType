import Foundation
import Testing

@testable import SayingTypePhone

@Suite("A trip to the app and back: the microphone first, then the window, then the return")
struct TripTests {

    typealias Facts = Trip.Facts

    private let press = UUID()
    private let start: TimeInterval = 5000

    private func trip() -> Trip { Trip(press: press, host: 41, at: start) }

    /// In front, with the microphone still opening.
    private let opening = Facts(place: .active, windowIsPossible: true)
    /// Listening, in front, with nothing else there yet.
    private let listening = Facts(
        place: .active, isListening: true, windowIsPossible: true, host: .unpaired)
    /// All that a return needs.
    private let all = Facts(
        place: .active, isListening: true, windowIsUp: true, windowIsPossible: true,
        host: .believed, hasAddress: true)

    private func near(_ value: TimeInterval?, _ expected: TimeInterval) -> Bool {
        guard let value else { return false }
        return abs(value - expected) < 0.0001
    }

    /// A trip that has asked to go back by identifier, 0.6 s after it began.
    private func asked(_ facts: Facts? = nil) -> Trip {
        var trip = trip()
        _ = trip.step(opening, at: start)
        #expect(trip.step(facts ?? all, at: start + 0.6) == [.goBack(.identifier)])
        return trip
    }

    // MARK: - The whole of it

    @Test("listening, the window, half a second in front, and back by the identifier")
    func whole() {
        var trip = trip()
        #expect(trip.step(opening, at: start + 0.05).isEmpty)
        // The microphone listens: the window is asked for, once.
        #expect(trip.step(listening, at: start + 0.25) == [.putWindowUp])
        #expect(trip.step(listening, at: start + 0.35).isEmpty)
        // All there, and not yet in front for half a second.
        #expect(trip.step(all, at: start + 0.45).isEmpty)
        #expect(trip.step(all, at: start + 0.6) == [.goBack(.identifier)])
        #expect(trip.isUnderWay)

        var leaving = all
        leaving.place = .inactive
        #expect(trip.step(leaving, at: start + 0.7).isEmpty)
        #expect(trip.isUnderWay)
        leaving.place = .background
        #expect(trip.step(leaving, at: start + 1.1).isEmpty)

        #expect(trip.outcome == .wentBack(.identifier))
        #expect(trip.went == .identifier)
        #expect(trip.tried == [.identifier])
        #expect(!trip.isUnderWay)
        #expect(near(trip.listeningAfter, 0.25))
        #expect(near(trip.windowAskedAfter, 0.25))
        #expect(near(trip.windowUpAfter, 0.45))
        #expect(near(trip.hostKnownAfter, 0.45))
        #expect(near(trip.askedBackAfter, 0.6))
        #expect(near(trip.leftAfter, 1.1))
        #expect(trip.hostVerdict == .believed)
    }

    @Test("the figures it is held to")
    func figures() {
        #expect(Trip.settle == 0.5)
        #expect(Trip.obeyWithin == 0.7)
        // Three seconds for the microphone, the window and the name, and then both
        // ways have their time.
        #expect(Trip.readyBy == 3)
        #expect(abs(Trip.longestInFront - 4.4) < 0.0001)
        #expect(abs(Trip.longestInFront - (Trip.readyBy + 2 * Trip.obeyWithin)) < 0.0001)
    }

    @Test("it carries the press and the keyboard's number, and no name")
    func whatItHolds() {
        let trip = trip()
        #expect(trip.press == press)
        #expect(trip.host == 41)
        // Nothing in it could hold which app: no text at all but the names of its cases.
        for child in Mirror(reflecting: trip).children {
            let kind = String(describing: type(of: child.value))
            #expect(!kind.contains("String"), "\(child.label ?? "?") is text")
            #expect(!kind.contains("URL"), "\(child.label ?? "?") is an address")
        }
    }

    // MARK: - The window

    @Test("the window is not asked for before the microphone listens")
    func microphoneFirst() {
        var trip = trip()
        for moment in stride(from: 0.0, to: 1.0, by: 0.1) {
            #expect(trip.step(opening, at: start + moment).isEmpty)
        }
        #expect(trip.windowAskedAfter == nil)
    }

    @Test("nor while it cannot be: not possible yet, or something of the system's is over the app")
    func windowWaits() {
        var trip = trip()
        var facts = listening
        facts.windowIsPossible = false
        #expect(trip.step(facts, at: start + 0.3).isEmpty)
        facts.windowIsPossible = true
        facts.place = .inactive
        #expect(trip.step(facts, at: start + 0.4).isEmpty)
        facts.place = .active
        #expect(trip.step(facts, at: start + 0.5) == [.putWindowUp])
    }

    @Test("no return without the window: behind another app nothing would show the recording")
    func noReturnWithoutTheWindow() {
        var trip = trip()
        var facts = all
        facts.windowIsUp = false
        var effects: [Trip.Effect] = []
        for moment in stride(from: 0.0, through: 2.9, by: 0.1) {
            effects += trip.step(facts, at: start + moment)
        }
        // Asked for, and waited for the whole three seconds.
        #expect(effects == [.putWindowUp])
        #expect(trip.isUnderWay)
        effects += trip.step(facts, at: start + 3.1)
        // Never left for.
        #expect(effects == [.putWindowUp])
        #expect(trip.outcome == .stayed(.noWindow))
        #expect(trip.tried.isEmpty)
    }

    @Test("a window that was refused is not waited for")
    func windowRefused() {
        var trip = trip()
        var facts = all
        facts.windowIsUp = false
        facts.windowFailed = true
        #expect(trip.step(facts, at: start + 0.3).isEmpty)
        #expect(trip.outcome == .stayed(.noWindow))
    }

    @Test("the window still goes up when the return was given up: it is what a swipe back needs")
    func windowAfterGivingUp() {
        var trip = trip()
        var facts = opening
        facts.canLearnHost = false
        #expect(trip.step(facts, at: start + 0.1).isEmpty)
        #expect(trip.outcome == .stayed(.hostUnknown))
        facts.isListening = true
        #expect(trip.step(facts, at: start + 0.3) == [.putWindowUp])
        #expect(trip.step(facts, at: start + 0.4).isEmpty)
        #expect(trip.outcome == .stayed(.hostUnknown))
    }

    @Test("a microphone that is slow: no return, and the window when it does listen")
    func microphoneSlow() {
        var trip = trip()
        var facts = opening
        facts.host = .believed
        #expect(trip.step(facts, at: start + 2.9).isEmpty)
        #expect(trip.isUnderWay)
        #expect(trip.step(facts, at: start + 3.1).isEmpty)
        #expect(trip.outcome == .stayed(.microphoneSlow))
        facts.isListening = true
        #expect(trip.step(facts, at: start + 3.6) == [.putWindowUp])
    }

    // MARK: - Which app

    @Test(
        "a name that is not believed is no name: the app stays",
        arguments: [HostPairing.Verdict.nobody, .unpaired, .another])
    func notBelieved(verdict: HostPairing.Verdict) {
        var trip = trip()
        var facts = all
        facts.host = verdict
        var effects: [Trip.Effect] = []
        for moment in stride(from: 0.0, through: 2.9, by: 0.1) {
            effects += trip.step(facts, at: start + moment)
        }
        // The record may catch up: waited for as long as the rest.
        #expect(trip.isUnderWay)
        effects += trip.step(facts, at: start + 3.1)
        #expect(effects.isEmpty)
        #expect(trip.outcome == .stayed(.hostUnknown))
        #expect(trip.hostVerdict == verdict)
        #expect(trip.hostKnownAfter == nil)
    }

    @Test("a name that comes late is waited for, until there would be no room for both ways")
    func nameComesLate() {
        var trip = trip()
        var facts = all
        facts.host = .unpaired
        #expect(trip.step(facts, at: start).isEmpty)
        #expect(trip.step(facts, at: start + 1.2).isEmpty)
        facts.host = .believed
        #expect(trip.step(facts, at: start + 1.3) == [.goBack(.identifier)])
        #expect(near(trip.hostKnownAfter, 1.3))
    }

    @Test("a record that cannot be read at all is not waited for")
    func recordMissing() {
        var trip = trip()
        var facts = all
        facts.canLearnHost = false
        facts.host = .nobody
        #expect(trip.step(facts, at: start + 0.1).isEmpty)
        #expect(trip.outcome == .stayed(.hostUnknown))
        #expect(!trip.couldLearnHost)
    }

    // MARK: - Two ways

    @Test("still in front 0.7 s after the identifier: the address, and after that it stays")
    func bothWays() {
        var trip = asked()
        #expect(trip.step(all, at: start + 1.25).isEmpty)
        #expect(trip.step(all, at: start + 1.35) == [.goBack(.address)])
        #expect(trip.isUnderWay)
        #expect(trip.step(all, at: start + 2.0).isEmpty)
        #expect(trip.isUnderWay)
        #expect(trip.step(all, at: start + 2.1).isEmpty)
        #expect(trip.outcome == .stayed(.notObeyed))
        #expect(trip.tried == [.identifier, .address])
        #expect(trip.went == nil)
        // When it first asked, not when it last did.
        #expect(near(trip.askedBackAfter, 0.6))
    }

    @Test("the address is what went, when that is the one that was obeyed")
    func addressWent() {
        var trip = asked()
        #expect(trip.step(all, at: start + 1.35) == [.goBack(.address)])
        var gone = all
        gone.place = .background
        _ = trip.step(gone, at: start + 1.8)
        #expect(trip.outcome == .wentBack(.address))
        #expect(trip.went == .address)
        #expect(trip.tried == [.identifier, .address])
    }

    @Test("an app with no address has one way")
    func noAddress() {
        var facts = all
        facts.hasAddress = false
        var trip = asked(facts)
        #expect(trip.step(facts, at: start + 1.35).isEmpty)
        #expect(trip.outcome == .stayed(.notObeyed))
        #expect(trip.tried == [.identifier])
    }

    @Test("with the call by identifier missing the address is the first way")
    func identifierMissing() {
        var trip = trip()
        var facts = all
        facts.canOpenByIdentifier = false
        _ = trip.step(facts, at: start)
        #expect(trip.step(facts, at: start + 0.6) == [.goBack(.address)])
        #expect(trip.step(facts, at: start + 1.35).isEmpty)
        #expect(trip.outcome == .stayed(.notObeyed))
    }

    @Test("with neither there is no way, and nothing is asked")
    func noWay() {
        var trip = trip()
        var facts = all
        facts.canOpenByIdentifier = false
        facts.hasAddress = false
        _ = trip.step(facts, at: start)
        #expect(trip.step(facts, at: start + 0.6).isEmpty)
        #expect(trip.outcome == .stayed(.noWay))
        #expect(trip.tried.isEmpty)
        #expect(trip.askedBackAfter == nil)
    }

    @Test("a call that says no is not waited on: the next way at once")
    func saidNo() {
        var trip = asked()
        #expect(
            trip.answered(.identifier, obeyed: false, facts: all, at: start + 0.61)
                == [.goBack(.address)])
        #expect(
            trip.answered(.address, obeyed: false, facts: all, at: start + 0.62).isEmpty)
        #expect(trip.outcome == .stayed(.notObeyed))
    }

    @Test("a call that says yes, or an answer about a way no longer in hand, changes nothing")
    func saidYes() {
        var trip = asked()
        let before = trip
        #expect(trip.answered(.identifier, obeyed: true, facts: all, at: start + 0.61).isEmpty)
        #expect(trip.answered(.address, obeyed: false, facts: all, at: start + 0.61).isEmpty)
        #expect(trip == before)
    }

    @Test("an app that is leaving is given twice as long before the way is counted as not obeyed")
    func leavingSlowly() {
        var trip = asked()
        var leaving = all
        leaving.place = .inactive
        #expect(trip.step(leaving, at: start + 1.4).isEmpty)
        #expect(trip.step(leaving, at: start + 1.95).isEmpty)
        #expect(trip.isUnderWay)
        #expect(trip.step(leaving, at: start + 2.05) == [.goBack(.address)])
    }

    @Test("each way answered in its time, the whole is over 4.4 seconds after it began")
    func longestInFront() {
        // The last moment at which the first way may be asked, looked at as often as
        // the app looks.
        var trip = trip()
        var facts = all
        facts.host = .unpaired
        _ = trip.step(facts, at: start)
        facts.host = .believed
        var moment = Trip.readyBy
        #expect(trip.step(facts, at: start + moment) == [.goBack(.identifier)])
        while trip.isUnderWay, moment < 10 {
            moment += 0.05
            _ = trip.step(facts, at: start + moment)
        }
        #expect(trip.outcome == .stayed(.notObeyed))
        // Within a look or two of the 4.4 seconds.
        #expect(moment <= Trip.longestInFront + 0.11)
    }

    // MARK: - Half a second in front

    @Test("the half second is counted from when the app is in use, and begins again")
    func settles() {
        var trip = trip()
        var facts = all
        facts.place = .inactive
        #expect(trip.step(facts, at: start).isEmpty)
        #expect(trip.step(facts, at: start + 0.6).isEmpty)
        facts.place = .active
        #expect(trip.step(facts, at: start + 0.7).isEmpty)
        #expect(trip.step(facts, at: start + 1.1).isEmpty)
        #expect(trip.step(facts, at: start + 1.2) == [.goBack(.identifier)])
    }

    @Test("with something of the system's over it when time is up, it does not ask")
    func covered() {
        var trip = trip()
        var facts = all
        facts.place = .inactive
        #expect(trip.step(facts, at: start).isEmpty)
        #expect(trip.step(facts, at: start + 2.9).isEmpty)
        #expect(trip.isUnderWay)
        #expect(trip.step(facts, at: start + 3.1).isEmpty)
        #expect(trip.outcome == .stayed(.covered))
        #expect(trip.tried.isEmpty)
    }

    // MARK: - Ends that are not a return

    @Test("the person left before it asked: nothing is asked afterwards")
    func leftByHand() {
        var trip = trip()
        _ = trip.step(listening, at: start + 0.2)
        var gone = all
        gone.place = .background
        #expect(trip.step(gone, at: start + 0.4).isEmpty)
        #expect(trip.outcome == .leftByHand)
        #expect(near(trip.leftAfter, 0.4))
        #expect(trip.step(all, at: start + 5).isEmpty)
        #expect(trip.tried.isEmpty)
    }

    @Test("the recording ended in front: there is nothing to go back for")
    func ended() {
        var trip = trip()
        var facts = all
        facts.recordingEnded = true
        facts.isListening = false
        #expect(trip.step(facts, at: start + 0.6).isEmpty)
        #expect(trip.outcome == .ended)
        #expect(trip.step(all, at: start + 1.2).isEmpty)
        #expect(trip.tried.isEmpty)
    }

    @Test("no window is asked for a recording that is over")
    func noWindowForNothing() {
        var trip = trip()
        var facts = listening
        facts.recordingEnded = true
        #expect(trip.step(facts, at: start + 0.3).isEmpty)
        #expect(trip.windowAskedAfter == nil)
    }

    @Test("left by hand after it stayed: when is kept, and what became of the return stands")
    func leftAfterStaying() {
        var trip = asked()
        _ = trip.answered(.identifier, obeyed: false, facts: all, at: start + 0.61)
        _ = trip.answered(.address, obeyed: false, facts: all, at: start + 0.62)
        #expect(trip.outcome == .stayed(.notObeyed))
        #expect(trip.leftAfter == nil)
        var gone = all
        gone.place = .background
        _ = trip.step(gone, at: start + 4)
        #expect(trip.outcome == .stayed(.notObeyed))
        #expect(near(trip.leftAfter, 4))
        gone.place = .active
        _ = trip.step(gone, at: start + 9)
        #expect(near(trip.leftAfter, 4))
    }

    @Test("when a keyboard took the recording is kept, the first time")
    func taken() {
        var trip = asked()
        #expect(trip.takenAfter == nil)
        trip.taken(at: start + 1.4)
        trip.taken(at: start + 2.4)
        #expect(near(trip.takenAfter, 1.4))
    }
}

@Suite("Whether the app the system names is the one the keyboard was in")
struct HostPairingTests {

    @Test("believed only when both numbers are known and the same")
    func believed() {
        #expect(HostPairing.verdict(named: true, isOwn: false, seen: [41], said: 41) == .believed)
        #expect(
            HostPairing.verdict(named: true, isOwn: false, seen: [7, 41], said: 41) == .believed)
    }

    @Test("a missing number on either side is a name that is not believed")
    func unpaired() {
        #expect(HostPairing.verdict(named: true, isOwn: false, seen: [41], said: nil) == .unpaired)
        #expect(HostPairing.verdict(named: true, isOwn: false, seen: [], said: 41) == .unpaired)
        #expect(HostPairing.verdict(named: true, isOwn: false, seen: [], said: nil) == .unpaired)
    }

    @Test("a number that is no process is a missing one")
    func noProcess() {
        #expect(HostPairing.verdict(named: true, isOwn: false, seen: [0], said: 0) == .unpaired)
        #expect(HostPairing.verdict(named: true, isOwn: false, seen: [-1], said: -1) == .unpaired)
        #expect(
            HostPairing.verdict(named: true, isOwn: false, seen: [0, 41], said: 0) == .unpaired)
    }

    @Test("another number is another app's keyboard: the record is behind")
    func another() {
        #expect(HostPairing.verdict(named: true, isOwn: false, seen: [40], said: 41) == .another)
        #expect(
            HostPairing.verdict(named: true, isOwn: false, seen: [40, 0], said: 41) == .another)
    }

    @Test("no name, or this app's own, is nobody, whatever the numbers say")
    func nobody() {
        #expect(HostPairing.verdict(named: false, isOwn: false, seen: [41], said: 41) == .nobody)
        #expect(HostPairing.verdict(named: true, isOwn: true, seen: [41], said: 41) == .nobody)
    }

    @Test("a keyboard takes a recording from the same app, or when either number is not known")
    func sameApp() {
        #expect(HostPairing.sameApp(asked: 41, own: 41))
        #expect(!HostPairing.sameApp(asked: 41, own: 40))
        #expect(HostPairing.sameApp(asked: nil, own: 40))
        #expect(HostPairing.sameApp(asked: 41, own: nil))
        #expect(HostPairing.sameApp(asked: nil, own: nil))
    }
}

@Suite("The second way back: an address that only brings the other app forward")
struct ReturnAddressTests {

    @Test("an app that is not listed has none")
    func unknown() {
        #expect(ReturnAddress.address(for: "com.example.somebody") == nil)
        #expect(ReturnAddress.address(for: "") == nil)
    }

    @Test("a browser is not listed, and Messages not by the address that writes a message")
    func noBrowser() {
        #expect(ReturnAddress.address(for: "com.apple.mobilesafari") == nil)
        // Seen in a simulator on iOS 27.3: `sms:` opened a new message over the list,
        // and `ichat://` brought Messages forward as it was left.
        #expect(ReturnAddress.address(for: "com.apple.MobileSMS")?.absoluteString == "ichat://")
        #expect(!ReturnAddress.addresses.values.contains { $0.hasPrefix("sms") })
        for address in ReturnAddress.addresses.values {
            #expect(!address.hasPrefix("http"))
        }
    }

    @Test("every address is the bare form: nobody, nothing to say, nothing to do")
    func bare() throws {
        #expect(!ReturnAddress.addresses.isEmpty)
        for (identifier, address) in ReturnAddress.addresses {
            let parts = try #require(URLComponents(string: address), "\(identifier)")
            #expect(parts.scheme?.isEmpty == false, "\(identifier)")
            #expect(parts.path.isEmpty, "\(identifier)")
            #expect(parts.query == nil, "\(identifier)")
            #expect(parts.fragment == nil, "\(identifier)")
            #expect(parts.user == nil, "\(identifier)")
            // What comes after the name is nothing, or the one word its maker gives
            // for opening the app and no more.
            #expect(["", "app", "open"].contains(parts.host ?? ""), "\(identifier)")
            #expect(ReturnAddress.address(for: identifier) != nil)
        }
    }

    @Test("the app's own address is not one of them, and is bare too")
    func ownAddress() throws {
        #expect(Trip.appAddress == "sayingtype://")
        for address in ReturnAddress.addresses.values {
            #expect(!address.hasPrefix(Trip.appScheme))
        }
    }

    @Test("the app declares the address its keyboard opens, and no other")
    func declared() throws {
        let plist = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("iOS/Config/App-Info.plist")
        let info = try #require(
            PropertyListSerialization.propertyList(from: Data(contentsOf: plist), format: nil)
                as? [String: Any])
        let types = try #require(info["CFBundleURLTypes"] as? [[String: Any]])
        let schemes = types.flatMap { $0["CFBundleURLSchemes"] as? [String] ?? [] }
        #expect(schemes == [Trip.appScheme])
    }
}

@Suite("What is said of a trip: one line on its screen, and what 測試資訊 keeps")
struct TripWordsTests {

    private let start: TimeInterval = 5000
    private let all = Trip.Facts(
        place: .active, isListening: true, windowIsUp: true, windowIsPossible: true,
        host: .believed, hasAddress: true)

    private func asked() -> Trip {
        var trip = Trip(press: UUID(), host: 41, at: start)
        _ = trip.step(Trip.Facts(place: .active, windowIsPossible: true), at: start)
        _ = trip.step(all, at: start + 0.6)
        return trip
    }

    @Test("on its way it says so, and from then on how to go back by hand")
    func line() {
        var trip = asked()
        #expect(TripWords.line(for: trip) == "正在回到原本的 app…")
        _ = trip.answered(.identifier, obeyed: false, facts: all, at: start + 0.61)
        _ = trip.answered(.address, obeyed: false, facts: all, at: start + 0.62)
        #expect(TripWords.line(for: trip) == "從螢幕底部往右滑，回到原本的 app")
    }

    @Test("the one button is a small word that is not the way to finish")
    func cancel() {
        #expect(TripWords.cancel == "取消")
        for word in ["完成", "結束", "好", "送出"] {
            #expect(!TripWords.cancel.contains(word))
            #expect(!TripWords.stay.contains(word))
        }
    }

    @Test("a return that went says by which way, and what was tried")
    func went() {
        var trip = asked()
        var gone = all
        gone.place = .background
        _ = trip.step(gone, at: start + 1.1)
        trip.taken(at: start + 1.9)
        #expect(TripWords.outcome(of: trip) == "自己回去了（識別碼）")
        #expect(TripWords.tried(in: trip) == "識別碼")
        #expect(TripWords.host(in: trip) == "知道；鍵盤有給號碼")
        #expect(TripWords.window(in: trip) == "有")
        #expect(TripWords.times(of: trip) == "聽 600　窗 600　知 600　問 600　離 1100　接 1900")
    }

    @Test("how long after the press it began is said in ms, and a dash when it is not known")
    func beganAfterThePress() {
        let cold = Trip(press: UUID(), host: 41, pressedAgo: 0.7284, at: start)
        #expect(TripWords.began(of: cold) == "728")
        #expect(TripWords.began(of: Trip(press: UUID(), host: 41, at: start)) == "—")
        #expect(cold.pressedAgo == 0.7284)
    }

    @Test("one that did not go says why, and which ways were asked")
    func stayed() {
        var trip = asked()
        _ = trip.answered(.identifier, obeyed: false, facts: all, at: start + 0.61)
        #expect(TripWords.outcome(of: trip) == "還在進行")
        _ = trip.answered(.address, obeyed: false, facts: all, at: start + 0.62)
        #expect(TripWords.outcome(of: trip) == "沒有回去：要求了沒有動")
        #expect(TripWords.tried(in: trip) == "識別碼、網址")
        #expect(TripWords.times(of: trip).hasSuffix("離 —　接 —"))
    }

    @Test(
        "an app that is not known says in what way, and whether the keyboard gave its number",
        arguments: [
            (HostPairing.Verdict.nobody, "不知道，系統沒有說；鍵盤沒給號碼"),
            (.unpaired, "不知道，號碼少一邊；鍵盤沒給號碼"),
            (.another, "不知道，號碼對不上；鍵盤沒給號碼"),
        ])
    func hostNotKnown(verdict: HostPairing.Verdict, words: String) {
        var trip = Trip(press: UUID(), host: nil, at: start)
        var facts = all
        facts.host = verdict
        _ = trip.step(facts, at: start + 3.1)
        #expect(trip.outcome == .stayed(.hostUnknown))
        #expect(TripWords.outcome(of: trip) == "沒有回去：不知道是哪個 app")
        #expect(TripWords.host(in: trip) == words)
        #expect(TripWords.tried(in: trip) == "沒有試")
    }

    @Test("a record that cannot be read, and a window that did not come, are each said")
    func theRest() {
        var noRecord = Trip(press: UUID(), host: 41, at: start)
        var facts = all
        facts.canLearnHost = false
        facts.host = .nobody
        _ = noRecord.step(facts, at: start + 0.1)
        #expect(TripWords.host(in: noRecord) == "不知道，讀不到系統的紀錄；鍵盤有給號碼")

        var noWindow = Trip(press: UUID(), host: 41, at: start)
        var without = all
        without.windowIsUp = false
        _ = noWindow.step(without, at: start + 0.3)
        #expect(TripWords.window(in: noWindow) == "沒有，要求了沒上來")
        without.windowIsPossible = false
        var notAsked = Trip(press: UUID(), host: 41, at: start)
        _ = notAsked.step(without, at: start + 3.1)
        #expect(TripWords.window(in: notAsked) == "沒有，沒有要求")
        #expect(TripWords.outcome(of: notAsked) == "沒有回去：小視窗沒有上來")
    }

    @Test("nothing said of a trip has room for a name: no identifier, no address, no dot")
    func noName() {
        var trip = asked()
        var gone = all
        gone.place = .background
        _ = trip.step(gone, at: start + 1.1)
        let said = [
            TripWords.outcome(of: trip), TripWords.tried(in: trip), TripWords.host(in: trip),
            TripWords.window(in: trip), TripWords.times(of: trip), TripWords.line(for: trip),
            TripWords.began(of: trip),
        ]
        for words in said {
            #expect(!words.contains("."))
            #expect(!words.contains(":"))
            #expect(!words.contains("/"))
        }
    }
}
