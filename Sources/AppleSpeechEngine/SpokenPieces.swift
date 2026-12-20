import Foundation
import SayingTypeCore

/// What the system's recogniser heard, put back together from the pieces it reports.
///
/// The recogniser does not answer once. It divides what it hears where the speaker stops,
/// and reports each piece when it has finished with it. Only the last carries `isFinal`,
/// and that result holds the last piece and nothing before it. Taking the final result
/// for the answer, as this engine did, kept the last sentence of a long dictation and
/// lost the rest: of 91 characters said in thirty seconds, 17 were written.
///
/// So every finished piece is kept, in the order heard. Two things the recogniser does
/// make that less simple than appending:
///
/// - When a recording ends in silence the last piece is reported twice, once as finished
///   and once as final, with the same words and the same times.
/// - Nothing says a later system will not report everything again in its final result,
///   as earlier ones did.
///
/// Both are the same stretch of sound heard again, and time tells: **a piece that begins
/// before the one before it had ended takes its place**, and the place of any others it
/// covers. Times are in the recording, not in the piece, so they can be compared.
///
/// No piece ends in a mark; the recogniser writes a comma inside a piece now and then
/// and never a full stop. Between two pieces goes the mark for a pause, a comma, because
/// a pause is what the recogniser divided at. It is not a full stop: a person stops to
/// think in the middle of a sentence, and a comma where a sentence ended is a small
/// thing beside a full stop where it had not.
struct SpokenPieces: Sendable, Equatable {

    struct Piece: Sendable, Equatable {
        var text: String
        var segments: [TranscriptSegment]

        var start: Double? { segments.first?.start }
        var end: Double? { segments.last?.end }
    }

    private(set) var pieces: [Piece] = []

    /// How far into the piece before it a new piece may begin and still be a new piece.
    /// The times are the recogniser's own estimates of where words lie; pieces as
    /// measured were never less than a second and a half apart.
    static let overlap = 0.25

    var isEmpty: Bool { pieces.isEmpty }

    /// Adds a finished piece, in place of whatever it is a second hearing of.
    mutating func add(text: String, segments: [TranscriptSegment]) {
        let text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return }
        let piece = Piece(text: text, segments: segments)

        if let start = piece.start {
            while let end = pieces.last?.end, start < end - Self.overlap {
                pieces.removeLast()
            }
        } else if pieces.last?.text == text {
            // No times to go by. The same words twice running are the repeat seen at
            // the end of a recording; anything else is kept, because text written twice
            // can be deleted and text dropped cannot be got back.
            pieces.removeLast()
        }
        pieces.append(piece)
    }

    /// Every word with its times, in the order heard.
    var segments: [TranscriptSegment] { pieces.flatMap(\.segments) }

    /// The pieces as one text.
    func text(language: String) -> String {
        let spaced = !Transcript.separator(for: language).isEmpty
        var joined = ""
        for piece in pieces {
            if let last = joined.last {
                if !Self.marks.contains(last) { joined += Self.pause(in: language) }
                if spaced { joined += " " }
            }
            joined += piece.text
        }
        return joined
    }

    /// The mark a pause is written with.
    static func pause(in language: String) -> String {
        let primary =
            language.lowercased().split(whereSeparator: { $0 == "-" || $0 == "_" }).first
            .map(String.init) ?? ""
        switch primary {
        case "zh", "yue": return "，"
        case "ja": return "、"
        default: return ","
        }
    }

    /// Marks after which a pause needs no mark of its own.
    private static let marks: Set<Character> = [
        "，", "。", "、", "？", "！", "；", "：", "…", ",", ".", "?", "!", ";", ":",
    ]
}
