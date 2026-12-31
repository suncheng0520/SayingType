import Foundation

/// Cuts a long recording into stretches an engine can take one at a time.
///
/// A cut in the wrong place costs a word: whatever was being said across it is heard twice
/// as two halves, or not at all. So each cut goes where the recording is quietest, within a
/// few seconds before the limit, on the reasoning that the quietest moment in any five
/// seconds of speech is far more likely to be a pause than a syllable. Nothing here knows
/// what speech is; it only measures loudness.
///
/// This exists for files, and for the few dictations that go on for minutes. A sentence is
/// seconds long and comes back from here as one piece, untouched. What is written where two
/// pieces meet is `LongRecording`'s to say.
public enum AudioSplitting {

    /// The ranges of `samples` to decode in turn. Together they cover every sample once.
    ///
    /// - Parameters:
    ///   - limit: the longest a piece may be, in seconds.
    ///   - search: how far back from the limit to look for a quiet moment, in seconds.
    public static func pieces(
        of samples: [Float],
        atMost limit: Double,
        searching search: Double = 5,
        sampleRate: Int = 16_000
    ) -> [Range<Int>] {
        let longest = max(1, Int(limit * Double(sampleRate)))
        guard samples.count > longest else {
            return samples.isEmpty ? [] : [0..<samples.count]
        }
        // Loudness is judged over a tenth of a second: long enough that the zero crossing
        // inside every vowel does not read as silence.
        let window = max(1, sampleRate / 10)
        // Never more than half the piece, so that a cut always makes progress.
        let reach = min(max(window, Int(search * Double(sampleRate))), longest / 2)

        var pieces: [Range<Int>] = []
        var start = 0
        while samples.count - start > longest {
            let end = start + longest
            let cut = quietestPoint(in: samples, from: end - reach, to: end, window: window)
            pieces.append(start..<cut)
            start = cut
        }
        pieces.append(start..<samples.count)
        return pieces
    }

    /// The centre of the quietest `window` samples between `from` and `to`.
    static func quietestPoint(in samples: [Float], from: Int, to: Int, window: Int) -> Int {
        guard to - from > window else { return to }
        var energy: Float = 0
        for index in from..<(from + window) { energy += samples[index] * samples[index] }
        var least = energy
        var best = from
        var position = from
        while position + window < to {
            energy += samples[position + window] * samples[position + window]
            energy -= samples[position] * samples[position]
            position += 1
            // Strictly less, so that in unbroken silence the earliest point wins and the
            // answer does not depend on rounding in the running sum.
            if energy < least {
                least = energy
                best = position
            }
        }
        return best + window / 2
    }
}
