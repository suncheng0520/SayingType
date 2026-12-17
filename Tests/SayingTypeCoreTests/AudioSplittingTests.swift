import Foundation
import Testing

@testable import SayingTypeCore

@Suite("Audio splitting")
struct AudioSplittingTests {

    /// A tone, loud enough to be unmistakably not silence.
    private func speech(seconds: Double, rate: Int = 16_000) -> [Float] {
        (0..<Int(seconds * Double(rate))).map { 0.5 * sin(Float($0) * 0.3) }
    }

    private func silence(seconds: Double, rate: Int = 16_000) -> [Float] {
        [Float](repeating: 0, count: Int(seconds * Double(rate)))
    }

    @Test("a recording within the limit is one piece, untouched")
    func shortRecordingIsOnePiece() {
        let samples = speech(seconds: 5)
        #expect(AudioSplitting.pieces(of: samples, atMost: 60) == [0..<samples.count])
        #expect(AudioSplitting.pieces(of: samples, atMost: 5) == [0..<samples.count])
    }

    @Test("an empty recording is no pieces at all")
    func emptyRecording() {
        #expect(AudioSplitting.pieces(of: [], atMost: 60).isEmpty)
    }

    @Test("a long recording is cut in the pause before the limit")
    func cutsInThePause() {
        // Speech, a half-second pause from 8.0 s to 8.5 s, then speech again.
        let samples = speech(seconds: 8) + silence(seconds: 0.5) + speech(seconds: 6)
        let pieces = AudioSplitting.pieces(of: samples, atMost: 10)
        #expect(pieces.count == 2)
        let cut = Double(pieces[0].upperBound) / 16_000
        #expect(cut >= 8.0)
        #expect(cut <= 8.5)
    }

    @Test("the pieces cover every sample exactly once, in order")
    func piecesCoverEverything() {
        let samples = speech(seconds: 47.3)
        let pieces = AudioSplitting.pieces(of: samples, atMost: 10)
        #expect(pieces.first?.lowerBound == 0)
        #expect(pieces.last?.upperBound == samples.count)
        for (earlier, later) in zip(pieces, pieces.dropFirst()) {
            #expect(earlier.upperBound == later.lowerBound)
        }
        #expect(pieces.allSatisfy { !$0.isEmpty })
    }

    @Test("no piece is longer than the limit")
    func piecesRespectTheLimit() {
        let samples = speech(seconds: 47.3)
        for piece in AudioSplitting.pieces(of: samples, atMost: 10) {
            #expect(piece.count <= 160_000)
        }
    }

    @Test("with no pause to be found, cutting still makes progress")
    func unbrokenSpeechStillSplits() {
        let samples = [Float](repeating: 0.5, count: 16_000 * 35)
        let pieces = AudioSplitting.pieces(of: samples, atMost: 10)
        #expect(pieces.count >= 4)
        // Never further back than the search reaches.
        #expect(pieces.dropLast().allSatisfy { $0.count >= 16_000 * 5 })
    }

    @Test("a pause further back than the search reaches is not used")
    func pauseOutsideTheSearchIsIgnored() {
        // The only pause is at 2 s; the search looks back 5 s from 10 s.
        let samples = speech(seconds: 2) + silence(seconds: 0.5) + speech(seconds: 12)
        let pieces = AudioSplitting.pieces(of: samples, atMost: 10)
        #expect(Double(pieces[0].upperBound) / 16_000 >= 5)
    }

    @Test("of two pauses in reach, the quieter one is where the cut goes")
    func prefersTheQuieterPause() {
        let murmur = [Float](repeating: 0.05, count: 8000)
        // A murmur at 6 s and true silence at 8 s.
        let samples =
            speech(seconds: 6) + murmur + speech(seconds: 1.5) + silence(seconds: 0.5)
            + speech(seconds: 6)
        let cut = Double(AudioSplitting.pieces(of: samples, atMost: 10)[0].upperBound) / 16_000
        #expect(cut >= 8.0)
        #expect(cut <= 8.5)
    }

    @Test("the search never reaches back past half the piece, however long it is asked to")
    func searchIsBoundedByThePiece() {
        let samples = silence(seconds: 1) + speech(seconds: 30)
        let pieces = AudioSplitting.pieces(of: samples, atMost: 10, searching: 60)
        #expect(pieces.dropLast().allSatisfy { $0.count >= 80_000 })
    }

    @Test("the sample rate decides how many samples the limit is")
    func sampleRateIsRespected() {
        let samples = [Float](repeating: 0.5, count: 8000 * 25)
        let pieces = AudioSplitting.pieces(of: samples, atMost: 10, sampleRate: 8000)
        #expect(pieces.allSatisfy { $0.count <= 80_000 })
        #expect(pieces.count >= 3)
    }

    @Test("in unbroken silence the earliest point is chosen, the same on every run")
    func silenceIsDeterministic() {
        let samples = silence(seconds: 25)
        let first = AudioSplitting.pieces(of: samples, atMost: 10)
        #expect(first == AudioSplitting.pieces(of: samples, atMost: 10))
        // Five seconds back from the limit, plus half the loudness window.
        #expect(first[0].upperBound == 80_000 + 800)
    }
}
