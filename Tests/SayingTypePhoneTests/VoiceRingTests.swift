import Foundation
import Testing

@testable import SayingTypePhone

@Suite("The ring round the keyboard's button: it moves with the voice, and with nothing else")
struct VoiceRingTests {

    /// A frame of the screen, sixty a second.
    private let frame: TimeInterval = 1.0 / 60
    /// How often the app says the loudness.
    private let word: TimeInterval = 0.05
    /// Some moment on the device's clock.
    private let start: TimeInterval = 5_000

    /// A ring shown frame by frame for as long as `levels` last, the app saying one of
    /// them every twentieth of a second, and then for `after` more with the app saying
    /// nothing new. Returns how far out it stood at every frame.
    private func play(
        _ levels: [Float], on ring: inout VoiceRing, from begin: TimeInterval? = nil,
        after: TimeInterval = 0
    ) -> [Double] {
        let begin = begin ?? start
        var reaches: [Double] = []
        let frames = Int(((Double(levels.count) * word + after) / frame).rounded())
        for number in 0..<frames {
            let now = begin + Double(number) * frame
            // The newest word the app has said by now: said at the end of its twentieth.
            let index = Int(((now - begin) / word).rounded(.down)) - 1
            let said = index < 0 ? nil : min(index, levels.count - 1)
            let loudness = said.map { Loudness(levels[$0], at: begin + Double($0 + 1) * word) }
            ring.follow(loudness, at: now)
            reaches.append(ring.reach)
        }
        return reaches
    }

    // MARK: - From loudness to how far out

    @Test("under the floor nothing, at full and over all the way, and in decibels between")
    func scale() {
        #expect(VoiceRing.reach(of: 0) == 0)
        #expect(VoiceRing.reach(of: VoiceRing.floor) == 0)
        #expect(VoiceRing.reach(of: VoiceRing.floor * 0.99) == 0)
        #expect(VoiceRing.reach(of: VoiceRing.full) == 1)
        #expect(VoiceRing.reach(of: 1) == 1)
        // Half way in decibels is the mean of the two as a ratio: 0.05 of 0.01 and 0.25.
        #expect(abs(VoiceRing.reach(of: 0.05) - 0.5) < 0.000_1)
        // And each doubling is the same step.
        let step = VoiceRing.reach(of: 0.04) - VoiceRing.reach(of: 0.02)
        #expect(abs(VoiceRing.reach(of: 0.08) - VoiceRing.reach(of: 0.04) - step) < 0.000_1)
        #expect(abs(VoiceRing.reach(of: 0.16) - VoiceRing.reach(of: 0.08) - step) < 0.000_1)
        var last = 0.0
        for level in stride(from: Float(0), through: 1, by: 0.001) {
            let reach = VoiceRing.reach(of: level)
            #expect(reach >= last && reach <= 1)
            last = reach
        }
    }

    @Test("a quiet room, as it was measured, does not move it; and what is no loudness is none")
    func floor() {
        // The loudest sample of a quiet quarter second through a display's microphone:
        // the least of 25 recordings, and the most.
        #expect(VoiceRing.reach(of: 0.0043) == 0)
        #expect(VoiceRing.reach(of: 0.0070) == 0)
        #expect(VoiceRing.reach(of: 0.0043 * 2) == 0)
        #expect(VoiceRing.reach(of: .nan) == 0)
        #expect(VoiceRing.reach(of: -1) == 0)
        #expect(VoiceRing.reach(of: .infinity) == 1)
        // A soft voice moves it visibly: a fifth of the way at twice the floor.
        #expect(VoiceRing.reach(of: 0.02) > 0.2)
    }

    // MARK: - Their voice, and nothing else

    @Test("with no sound it is at rest: exactly, and at every frame")
    func quiet() {
        var ring = VoiceRing()
        let room: [Float] = Array(repeating: 0.004, count: 60)
        #expect(play(room, on: &ring).allSatisfy { $0 == 0 })
        #expect(play(Array(repeating: 0, count: 60), on: &ring).allSatisfy { $0 == 0 })
    }

    @Test("with nothing said by the app at all it is at rest")
    func nothingSaid() {
        var ring = VoiceRing()
        for number in 0..<120 {
            ring.follow(nil, at: start + Double(number) * frame)
            #expect(ring.reach == 0)
        }
    }

    @Test("when the app says nothing any more, a ring that was out goes back to rest")
    func saysNothingAnyMore() {
        var ring = VoiceRing()
        _ = play(Array(repeating: 0.25, count: 10), on: &ring)
        #expect(ring.reach == 1)
        // The recording ended: the app said nothing in the bytes and took them away.
        var now = start + 0.5
        ring.follow(nil, at: now)
        let first = ring.reach
        #expect(first < 1)
        while now < start + 1.5 {
            now += frame
            ring.follow(nil, at: now)
        }
        #expect(ring.reach == 0)
    }

    @Test("speaking moves it at the next frame, and it is nearly all the way out in 0.15 s")
    func atOnce() {
        var ring = VoiceRing()
        ring.follow(nil, at: start)
        let loud = Loudness(0.25, at: start)
        ring.follow(loud, at: start + frame)
        #expect(ring.reach > 0.3)
        var now = start + frame
        while now < start + 0.15 {
            now += frame
            ring.follow(Loudness(0.25, at: now), at: now)
        }
        #expect(ring.reach > 0.95)
    }

    @Test("a voice already there at the ring's first frame brings it out at its pace, not at once")
    func firstFrame() {
        var ring = VoiceRing()
        ring.follow(Loudness(0.25, at: start), at: start)
        #expect(ring.reach == 0)
        ring.follow(Loudness(0.25, at: start), at: start + frame)
        #expect(ring.reach > 0.3 && ring.reach < 0.4)
    }

    @Test("out quickly and back slowly")
    func paces() {
        var ring = VoiceRing()
        ring.follow(nil, at: start)
        // Out: two thirds of the way after `rise`.
        ring.follow(Loudness(0.25, at: start), at: start + VoiceRing.rise)
        #expect(abs(ring.reach - (1 - exp(-1))) < 0.000_1)

        // All the way out, and then the room is quiet.
        var out = VoiceRing()
        _ = play(Array(repeating: 0.25, count: 20), on: &out)
        #expect(out.reach == 1)
        let quiet = start + 1
        out.follow(Loudness(0.25, at: quiet), at: quiet)
        out.follow(Loudness(0.002, at: quiet + VoiceRing.fall), at: quiet + VoiceRing.fall)
        #expect(abs(out.reach - exp(-1)) < 0.000_1)
        #expect(VoiceRing.fall > 3 * VoiceRing.rise)
    }

    @Test("the voice stopped: within a point of rest in half a second, at rest exactly in one")
    func comesToRest() {
        var ring = VoiceRing()
        let said: [Float] = Array(repeating: 0.2, count: 20) + Array(repeating: 0.003, count: 30)
        let reaches = play(said, on: &ring)
        #expect(reaches.count == 150)
        #expect(reaches[59] > 0.9)
        // The first quiet word is said at 1.05 s, which is frame 63. Going back the
        // whole time from there, never out again.
        for (earlier, later) in zip(reaches[63...], reaches[64...]) { #expect(later <= earlier) }
        let point = 1 / (VoiceRing.widest - VoiceRing.rest)
        #expect(reaches[63 + 30] < point)
        #expect(reaches[63 + 60] == 0)
        #expect(reaches.last == 0)
        #expect(ring.reach == 0)
    }

    @Test("a number that is not renewed counts as silence after a quarter of a second")
    func notRenewed() {
        var ring = VoiceRing()
        // The app said it was loud, and then was stopped: its last word stays.
        let last = Loudness(0.25, at: start)
        var now = start
        while now <= start + VoiceRing.longestUnrenewed {
            ring.follow(last, at: now)
            now += frame
        }
        // Believed for as long as it may be: the ring is out.
        #expect(ring.reach > 0.99)
        let wide = ring.reach
        ring.follow(last, at: now)
        #expect(ring.reach < wide)
        while now < start + 2 {
            now += frame
            ring.follow(last, at: now)
        }
        #expect(ring.reach == 0)

        // Found already old, it never moves the ring at all.
        var late = VoiceRing()
        for number in 0..<30 {
            late.follow(last, at: start + 0.3 + Double(number) * frame)
            #expect(late.reach == 0)
        }
    }

    @Test("a number dated ahead of the clock is not believed either")
    func datedAhead() {
        var ring = VoiceRing()
        for number in 0..<30 {
            let now = start + Double(number) * frame
            ring.follow(Loudness(0.25, at: now + 0.2), at: now)
            #expect(ring.reach == 0)
        }
        // A thousandth is how finely the moment is kept, so that much ahead is nothing.
        var close = VoiceRing()
        close.follow(Loudness(0.25, at: start + 0.001), at: start)
        close.follow(Loudness(0.25, at: start + 0.001), at: start + frame)
        #expect(close.reach > 0)
    }

    // MARK: - The recorder's nothing-new

    @Test("exactly nothing between two readings with sound is no news: the ring does not shiver")
    func nothingNew() {
        // What the app says in the middle of a word: every other reading is 0, for want
        // of anything new from the microphone.
        var ring = VoiceRing()
        let said: [Float] = (0..<40).map { $0 % 2 == 0 ? 0.2 : 0 }
        let reaches = play(said, on: &ring)
        let steady = VoiceRing.reach(of: 0.2)
        // Once it is out, it stays out.
        for reach in reaches[30...] { #expect(abs(reach - steady) < 0.01) }

        // And two in a row, which the microphone's slowest handing-over makes.
        var slower = VoiceRing()
        let twos: [Float] = (0..<45).map { $0 % 3 == 0 ? 0.2 : 0 }
        for reach in play(twos, on: &slower)[30...] { #expect(abs(reach - steady) < 0.01) }
    }

    @Test("it is passed over for a little over a tenth of a second and no longer")
    func heldBriefly() {
        var ring = VoiceRing()
        let said: [Float] = Array(repeating: 0.2, count: 10) + Array(repeating: 0, count: 20)
        let reaches = play(said, on: &ring, after: 1)
        let steady = VoiceRing.reach(of: 0.2)
        // The last sound was said at 0.5 s. Two readings of nothing later it still
        // stands; from the third, 0.15 s on, it goes back.
        #expect(abs(reaches[Int(0.64 / frame)] - steady) < 0.01)
        #expect(reaches[Int(0.75 / frame)] < steady - 0.1)
        #expect(reaches.last == 0)
    }

    @Test("nothing with no sound before it is silence at once")
    func nothingFirst() {
        var ring = VoiceRing()
        #expect(play(Array(repeating: 0, count: 10), on: &ring).allSatisfy { $0 == 0 })
        // And after a silence that was heard as one, a 0 is not held either.
        var after = VoiceRing()
        let said: [Float] = [0.2, 0.2, 0.2, 0.003, 0.003, 0.003, 0.003, 0, 0, 0]
        let reaches = play(said, on: &after, after: 2)
        #expect(reaches.last == 0)
        let peak = reaches.max() ?? 0
        let turn = reaches.firstIndex(of: peak) ?? 0
        for (earlier, later) in zip(reaches[turn...], reaches[(turn + 1)...]) {
            #expect(later <= earlier)
        }
    }

    // MARK: - The frames

    @Test("the same frame asked twice moves it once, and a clock that runs back not at all")
    func frames() {
        var ring = VoiceRing()
        let loud = Loudness(0.25, at: start)
        ring.follow(loud, at: start)
        ring.follow(loud, at: start + frame)
        let once = ring
        ring.follow(loud, at: start + frame)
        #expect(ring == once)
        ring.follow(loud, at: start + frame - 0.01)
        #expect(ring.reach == once.reach)
    }

    @Test("frames that came late do not overshoot: never further out than the loudness puts it")
    func lateFrames() {
        var ring = VoiceRing()
        ring.follow(nil, at: start)
        let soft = Loudness(0.05, at: start + 3)
        ring.follow(soft, at: start + 3)
        ring.follow(soft, at: start + 3.2)
        #expect(ring.reach <= VoiceRing.reach(of: soft.level))
        #expect(ring.reach > 0.49)
    }

    @Test("a sentence with a pause in it: out while it is spoken, at rest in the pause and after")
    func aSentence() {
        var ring = VoiceRing()
        let spoken: [Float] = [0.18, 0, 0.22, 0.09, 0, 0.2, 0.15, 0, 0.21, 0.07, 0, 0.19]
        let pause: [Float] = Array(repeating: 0.004, count: 24)
        let reaches = play(spoken + pause + spoken + pause, on: &ring)
        let perWord = Int((word / frame).rounded())
        let firstPauseEnds = (spoken.count + pause.count) * perWord
        let lastSpokenEnds = (2 * spoken.count + pause.count) * perWord
        // In the middle of each stretch of speech it is well out.
        #expect(reaches[spoken.count * perWord / 2] > 0.6)
        #expect(reaches[firstPauseEnds + spoken.count * perWord / 2] > 0.6)
        // By the end of each pause it is at rest.
        #expect(reaches[firstPauseEnds - 1] == 0)
        #expect(reaches.last == 0)
        #expect(reaches[lastSpokenEnds - 1] > 0.5)
        #expect(reaches.allSatisfy { $0 >= 0 && $0 <= 1 })
    }

    // MARK: - As it is drawn

    @Test("at rest a narrow band round the button, and as wide as it goes when the voice is loud")
    func shown() {
        let rest = VoiceRing.shown(reach: 0, reducesMotion: false)
        let widest = VoiceRing.shown(reach: 1, reducesMotion: false)
        #expect(rest.diameter == VoiceRing.rest)
        #expect(widest.diameter == VoiceRing.widest)
        #expect(VoiceRing.rest > VoiceRing.button + 6)
        #expect(VoiceRing.widest >= VoiceRing.rest + 20)
        let half = VoiceRing.shown(reach: 0.5, reducesMotion: false)
        #expect(half.diameter == (VoiceRing.rest + VoiceRing.widest) / 2)
        // What is no reach is brought to the nearer end.
        #expect(VoiceRing.shown(reach: -3, reducesMotion: false) == rest)
        #expect(VoiceRing.shown(reach: 7, reducesMotion: false) == widest)
        #expect(VoiceRing.shown(reach: .nan, reducesMotion: false) == rest)
        for reach in stride(from: 0.0, through: 1, by: 0.05) {
            let shown = VoiceRing.shown(reach: reach, reducesMotion: false)
            #expect(shown.opacity > 0.1 && shown.opacity < 0.3)
        }
    }

    @Test("for somebody who asked for less motion: one size, and more colour when they are heard")
    func lessMotion() {
        var last = 0.0
        for reach in stride(from: 0.0, through: 1, by: 0.05) {
            let shown = VoiceRing.shown(reach: reach, reducesMotion: true)
            #expect(shown.diameter == VoiceRing.still)
            #expect(shown.opacity > last)
            last = shown.opacity
        }
        let quiet = VoiceRing.shown(reach: 0, reducesMotion: true).opacity
        let loud = VoiceRing.shown(reach: 1, reducesMotion: true).opacity
        // Seen to be there at rest, and plainly stronger when heard.
        #expect(quiet >= 0.08)
        #expect(loud >= 3 * quiet && loud <= 0.5)
    }

    @Test("on a dark keyboard it has more colour and is the same size")
    func onDark() {
        for still in [false, true] {
            for reach in stride(from: 0.0, through: 1, by: 0.1) {
                let light = VoiceRing.shown(reach: reach, reducesMotion: still)
                let dark = VoiceRing.shown(reach: reach, reducesMotion: still, isDark: true)
                #expect(dark.diameter == light.diameter)
                #expect(abs(dark.opacity - light.opacity * VoiceRing.onDark) < 0.000_001)
                // Never so much that the button is lost in it.
                #expect(dark.opacity > light.opacity && dark.opacity < 0.7)
                #expect(VoiceRing.shown(reach: reach, reducesMotion: still, isDark: false) == light)
            }
        }
    }

    @Test("at its widest it reaches neither column of keys, on the narrowest phone or any other")
    func room() {
        #expect(KeyboardRoom.between(width: KeyboardRoom.narrowest) == 152)
        #expect(KeyboardRoom.between(width: 375) == 183)
        for width in stride(from: KeyboardRoom.narrowest, through: 1400, by: 1) {
            let between = KeyboardRoom.between(width: width)
            // Three points clear on either side at the least.
            #expect(between - VoiceRing.widest >= 6)
            #expect(between - VoiceRing.still >= 6)
        }
        // The columns change width where the ring would otherwise be squeezed.
        #expect(KeyboardRoom.column(width: 359) == 70)
        #expect(KeyboardRoom.column(width: 360) == 82)
        #expect(KeyboardRoom.between(width: 360) >= VoiceRing.widest + 6)
    }
}
