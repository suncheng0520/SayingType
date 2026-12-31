import Foundation

/// A recording longer than an engine takes at once, read a piece at a time.
///
/// `AudioSplitting` says where it is cut. Each piece is read alone and its words are what is
/// typed, joined in order. What is added here is the mark at each cut: the engine closed
/// every piece with a full stop, and half of them were in the middle of a sentence. So the
/// engine is asked once more about a few seconds on either side of the cut, and the mark is
/// the one it writes there when it hears both; see `PieceEnding`.
///
/// It costs one short reading for every cut, and nothing for a recording in one piece.
public enum LongRecording {

    /// How much is listened to again on each side of a cut, in seconds.
    ///
    /// Enough before it to find the place by its words, and enough after it to hear whether
    /// the sentence goes on. Of 24 cuts in twelve synthesised recordings of two minutes,
    /// half were inside a sentence and half between two. This told them apart but for one,
    /// and so did twenty seconds before and twelve after, at more than twice the length.
    static let before = 8.0
    static let after = 6.0

    /// The text of every piece something was said in, with its times, each ending in the
    /// mark that belongs there.
    ///
    /// - Parameters:
    ///   - pieces: the stretches to read, in order and with nothing between them.
    ///   - read: the text of a stretch, or nil when nothing was said in it. Asked for the
    ///     pieces first, and then for the stretch across each cut that needs it.
    public static func segments(
        of pieces: [Range<Int>],
        sampleRate: Double = 16_000,
        read: (Range<Int>) throws -> String?
    ) rethrows -> [TranscriptSegment] {
        var said: [(piece: Range<Int>, text: String)] = []
        for piece in pieces {
            guard let text = try read(piece), !text.isEmpty else { continue }
            said.append((piece, text))
        }
        let end = pieces.last?.upperBound ?? 0
        for index in said.indices.dropLast() where PieceEnding.isClosed(said[index].text) {
            let cut = said[index].piece.upperBound
            let stretch =
                max(0, cut - Int(before * sampleRate))..<min(end, cut + Int(after * sampleRate))
            let heard = try read(stretch) ?? ""
            // The cut is this far through the stretch, so its words end about as far
            // through the text. Speech is uneven, so that only chooses between places.
            let share = Double(cut - stretch.lowerBound) / Double(stretch.count)
            let expected = Int(share * Double(PieceEnding.spokenCount(heard)))
            said[index].text = PieceEnding.mended(said[index].text) { words in
                PieceEnding.mark(
                    after: words, in: heard, near: expected, lengths: [8, 6, 4, 3])
            }
        }
        return said.map { piece, text in
            TranscriptSegment(
                text: text,
                start: Double(piece.lowerBound) / sampleRate,
                end: Double(piece.upperBound) / sampleRate)
        }
    }

    /// The pieces as one text.
    public static func text(of segments: [TranscriptSegment], language: String) -> String {
        let separator = Transcript.separator(for: language)
        return segments.reduce("") {
            PieceEnding.joined($0, $1.text, separator: separator)
        }
    }
}
