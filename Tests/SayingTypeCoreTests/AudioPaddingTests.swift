import Foundation
import Testing

@testable import SayingTypeCore

@Suite("Audio padding")
struct AudioPaddingTests {

    @Test("a short recording is lengthened with silence, and what was said is untouched")
    func shortRecordingIsPadded() {
        let spoken: [Float] = (0..<8000).map { Float($0 % 7) / 10 }
        let padded = AudioPadding.padded(spoken, toAtLeast: 2)
        #expect(padded.count == 32000)
        #expect(Array(padded.prefix(8000)) == spoken)
        #expect(padded.dropFirst(8000).allSatisfy { $0 == 0 })
    }

    @Test("a recording already long enough comes back exactly as it was")
    func longRecordingIsUnchanged() {
        let spoken = [Float](repeating: 0.25, count: 40000)
        #expect(AudioPadding.padded(spoken, toAtLeast: 2) == spoken)
        let exact = [Float](repeating: 0.25, count: 32000)
        #expect(AudioPadding.padded(exact, toAtLeast: 2) == exact)
    }

    @Test("an empty recording stays empty, so silence is never manufactured")
    func emptyStaysEmpty() {
        #expect(AudioPadding.padded([], toAtLeast: 2).isEmpty)
    }

    @Test("the sample rate decides how many samples a second is")
    func sampleRateIsRespected() {
        let spoken = [Float](repeating: 0.5, count: 100)
        #expect(AudioPadding.padded(spoken, toAtLeast: 1, sampleRate: 8000).count == 8000)
        #expect(AudioPadding.padded(spoken, toAtLeast: 0.5, sampleRate: 16000).count == 8000)
    }

    @Test("a length that is not a whole number of samples is rounded up, never short")
    func fractionalLengthRoundsUp() {
        let spoken = [Float](repeating: 0.5, count: 10)
        #expect(AudioPadding.padded(spoken, toAtLeast: 0.00101, sampleRate: 16000).count == 17)
    }

    @Test("arguments that make no sense change nothing")
    func nonsenseIsIgnored() {
        let spoken = [Float](repeating: 0.5, count: 10)
        #expect(AudioPadding.padded(spoken, toAtLeast: 0) == spoken)
        #expect(AudioPadding.padded(spoken, toAtLeast: -1) == spoken)
        #expect(AudioPadding.padded(spoken, toAtLeast: 2, sampleRate: 0) == spoken)
    }
}
