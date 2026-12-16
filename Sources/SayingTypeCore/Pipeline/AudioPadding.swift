import Foundation

/// Lengthens a recording with silence, for recognisers that will not look at a short one.
///
/// "好", "對" and "一二三" are each under a second of speech, and a second is exactly what
/// one recogniser declines to decode: it leaves the last second of any clip alone, so that a
/// long recording does not end in an invented sentence, and a clip shorter than that margin
/// is therefore never decoded at all. Nothing is returned and nothing says why.
///
/// Trailing silence is not a trick played on the model. Whisper pads every clip to thirty
/// seconds with silence before it listens, so the model hears the same thing either way;
/// only the bookkeeping around it changes.
public enum AudioPadding {

    /// The samples, followed by enough zeros to last `seconds`. Returned unchanged when
    /// already that long, when empty, or when the arguments make no sense.
    ///
    /// An empty recording stays empty: there is nothing in it to hear, and padding it would
    /// hand a recogniser pure silence to invent something over.
    public static func padded(
        _ samples: [Float],
        toAtLeast seconds: Double,
        sampleRate: Double = 16000
    ) -> [Float] {
        guard !samples.isEmpty, seconds > 0, sampleRate > 0 else { return samples }
        let wanted = Int((seconds * sampleRate).rounded(.up))
        guard samples.count < wanted else { return samples }
        return samples + [Float](repeating: 0, count: wanted - samples.count)
    }
}
