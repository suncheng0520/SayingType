import Foundation
import Testing

@testable import SayingTypePhone

@Suite("A delete key held down: it repeats, and it stops")
struct HeldDeleteTests {

    private let noon = Date(timeIntervalSinceReferenceDate: 800_000_000)

    private func after(_ seconds: TimeInterval) -> Date { noon.addingTimeInterval(seconds) }

    /// A key held from noon, asked whenever it says the next character is due, until it
    /// says none is. Returns when each character went, the one at the press not counted.
    private func heldToTheEnd() -> [TimeInterval] {
        var key = HeldDelete()
        key.pressed(at: noon)
        var went: [TimeInterval] = []
        while let next = key.next {
            #expect(key.due(at: next) == true)
            went.append(next.timeIntervalSince(noon))
            #expect(went.count < 1000)
            if went.count >= 1000 { break }
        }
        return went
    }

    @Test("nothing goes until the key has been held for half a second")
    func delay() {
        var key = HeldDelete()
        #expect(!key.isHeld)
        #expect(key.next == nil)
        key.pressed(at: noon)
        #expect(key.isHeld)
        #expect(key.next == after(HeldDelete.delay))
        #expect(key.due(at: after(0.1)) == false)
        #expect(key.due(at: after(0.49)) == false)
        #expect(key.next == after(0.5))
        #expect(key.due(at: after(0.5)) == true)
    }

    @Test("held, one goes every tenth of a second")
    func repeats() {
        let went = heldToTheEnd()
        #expect(went.first == 0.5)
        for (earlier, later) in zip(went, went.dropFirst()) {
            #expect(abs(later - earlier - HeldDelete.interval) < 0.000_001)
        }
    }

    @Test("it stops by itself ten seconds after the press, with the key still down")
    func stopsByItself() {
        let went = heldToTheEnd()
        // Ninety-six in all if the last falls on the tenth second itself.
        #expect(went.count == 95 || went.count == 96)
        #expect((went.last ?? 0) <= HeldDelete.longest)
        #expect((went.last ?? 0) > HeldDelete.longest - 2 * HeldDelete.interval)

        var key = HeldDelete()
        key.pressed(at: noon)
        _ = key.due(at: after(0.5))
        // Asked late, past the end: nothing goes, and it is no longer held.
        #expect(key.due(at: after(10.01)) == false)
        #expect(!key.isHeld)
        #expect(key.next == nil)
        #expect(key.due(at: after(10.2)) == false)
    }

    @Test("asked a hundred times a second for a minute, no more goes than held for ten seconds")
    func neverMoreThanTheBound() {
        var key = HeldDelete()
        key.pressed(at: noon)
        var count = 0
        var lastAt: TimeInterval = 0
        for step in 1...6000 {
            let at = Double(step) / 100
            if key.due(at: after(at)) {
                count += 1
                lastAt = at
            }
        }
        #expect(count >= 85)
        #expect(count <= 96)
        #expect(lastAt <= HeldDelete.longest)
    }

    @Test("a clock that was held up is not made up for: one goes, and the next a tenth later")
    func noCatchingUp() {
        var key = HeldDelete()
        key.pressed(at: noon)
        #expect(key.due(at: after(0.5)) == true)
        // Nothing asked for two seconds, in which twenty would have gone.
        #expect(key.due(at: after(2.6)) == true)
        #expect(key.due(at: after(2.6)) == false)
        #expect(key.due(at: after(2.65)) == false)
        #expect(abs((key.next ?? noon).timeIntervalSince(after(2.7))) < 0.000_001)
        #expect(key.due(at: after(2.71)) == true)
    }

    @Test("the first repeat is not made up for either")
    func noCatchingUpAtTheStart() {
        var key = HeldDelete()
        key.pressed(at: noon)
        #expect(key.due(at: after(3)) == true)
        #expect(key.due(at: after(3.05)) == false)
        #expect(key.due(at: after(3.11)) == true)
    }

    @Test("once the finger has lifted nothing goes, whenever it is asked")
    func released() {
        var key = HeldDelete()
        key.pressed(at: noon)
        #expect(key.due(at: after(0.5)) == true)
        key.released()
        #expect(!key.isHeld)
        #expect(key.next == nil)
        #expect(key.due(at: after(0.6)) == false)
        #expect(key.due(at: after(5)) == false)
        // And a lift before it ever repeated.
        var tapped = HeldDelete()
        tapped.pressed(at: noon)
        tapped.released()
        #expect(tapped.due(at: after(0.5)) == false)
    }

    @Test("a key never pressed has nothing due")
    func neverPressed() {
        var key = HeldDelete()
        #expect(key.due(at: noon) == false)
        #expect(key.next == nil)
    }

    @Test("a second press begins again from itself")
    func pressedAgain() {
        var key = HeldDelete()
        key.pressed(at: noon)
        #expect(key.due(at: after(0.5)) == true)
        key.released()
        key.pressed(at: after(9.8))
        #expect(key.due(at: after(10)) == false)
        #expect(key.isHeld)
        #expect(key.due(at: after(10.31)) == true)
        #expect(key.due(at: after(19.7)) == true)
        #expect(key.due(at: after(19.9)) == false)
        #expect(!key.isHeld)
    }

    @Test("a press whose lift was never heard does not shorten the next: it begins from itself")
    func pressedAgainWithNoLift() {
        var key = HeldDelete()
        key.pressed(at: noon)
        key.pressed(at: after(3))
        #expect(key.next == after(3.5))
        #expect(key.due(at: after(3.2)) == false)
        #expect(key.due(at: after(3.5)) == true)
        #expect(key.due(at: after(12.9)) == true)
        #expect(key.isHeld)
        #expect(key.due(at: after(13.1)) == false)
        #expect(!key.isHeld)
    }

    @Test("a clock that ran backwards ends it")
    func clockWentBack() {
        var key = HeldDelete()
        key.pressed(at: noon)
        #expect(key.due(at: after(-1)) == false)
        #expect(!key.isHeld)
    }
}
