import Foundation

/// One run of text sharing a single origin.
public struct Segment: Sendable, Codable, Hashable {
    /// The text as it currently stands.
    public var text: String
    /// Nil means this text is untouched since recognition.
    public var edit: Edit?
    /// True when this segment is the tail of a run that was split, so that reconstructing
    /// the recognised text does not count the same `Edit.original` more than once.
    public var continuesPrevious: Bool

    public init(text: String, edit: Edit? = nil, continuesPrevious: Bool = false) {
        self.text = text
        self.edit = edit
        self.continuesPrevious = continuesPrevious
    }

    /// The dictionary category, if this segment came from the dictionary layer.
    public var category: String? {
        edit?.layer == .dictionary ? edit?.category : nil
    }

    public var isDictionarySpan: Bool { edit?.layer == .dictionary }

    /// Whether this segment's text actually differs from what was recognised.
    ///
    /// A segment can carry an edit and still be unchanged. The dictionary annotates terms
    /// the user already said in canonical form, so that rules see the same categories
    /// whichever way the user phrased it. Only a segment where this is true is something to
    /// show the user as a change.
    public var isChange: Bool {
        guard let edit else { return false }
        return !continuesPrevious && edit.original != text
    }

    /// This segment's contribution to the recognised text.
    public var originalText: String {
        guard let edit else { return text }
        return continuesPrevious ? "" : edit.original
    }

    /// Whether this is the record of text that was taken out: nothing now, something
    /// before. It has no place in `rendered` and no neighbours, and exists so that what was
    /// removed can be shown and put back.
    public var isRemoval: Bool { text.isEmpty && !originalText.isEmpty }
}

/// An edit the system declined to apply, offered to the user instead.
public struct Suggestion: Sendable, Codable, Hashable {
    /// Character offsets into `rendered` at the time the suggestion was raised.
    public var offsets: Range<Int>
    /// What the system would have written.
    public var proposed: String
    public var edit: Edit

    public init(offsets: Range<Int>, proposed: String, edit: Edit) {
        self.offsets = offsets
        self.proposed = proposed
        self.edit = edit
    }
}

/// The intermediate representation carried from recognition to the cursor.
///
/// The text is held as a sequence of segments rather than as a string plus a list of ranges.
/// Every layer edits the text, and ranges recorded against an earlier version of the string
/// are invalidated by the first edit that shifts anything. Segments keep provenance attached
/// to the text it describes, so it survives editing without offset bookkeeping, and the
/// neighbour questions the rule engine asks ("is the run to my left a book title?") become
/// ordinary array lookups.
public struct AnnotatedText: Sendable, Codable, Hashable {
    public private(set) var segments: [Segment]
    /// Edits that were not confident enough to apply. See `Certainty`.
    public private(set) var suggestions: [Suggestion]

    public init(raw: String) {
        segments = raw.isEmpty ? [] : [Segment(text: raw)]
        suggestions = []
    }

    public init(segments: [Segment], suggestions: [Suggestion] = []) {
        self.segments = segments
        self.suggestions = suggestions
    }

    /// What the user sees, and the only thing that reaches the cursor.
    public var rendered: String { segments.map(\.text).joined() }

    /// What recognition produced, reconstructed by undoing every edit. Used for diffing and
    /// for checking that the pipeline did not invent content.
    public var original: String { segments.map(\.originalText).joined() }

    /// Length of `rendered` in characters.
    public var count: Int { segments.reduce(0) { $0 + $1.text.count } }

    public var isEmpty: Bool { segments.allSatisfy(\.text.isEmpty) }

    // MARK: - Editing

    public enum EditError: Error, Equatable, CustomStringConvertible {
        /// A lower-authority layer tried to change text an earlier layer produced.
        case protectedSpan(attempted: Layer, protectedBy: Layer, text: String)
        case outOfBounds(Range<Int>, length: Int)

        public var description: String {
            switch self {
            case .protectedSpan(let attempted, let protectedBy, let text):
                "the \(attempted) layer may not edit \"\(text)\", which the \(protectedBy) layer produced"
            case .outOfBounds(let range, let length):
                "offsets \(range.lowerBound)..<\(range.upperBound) fall outside text of length \(length)"
            }
        }
    }

    /// Replaces a character range of `rendered` and records why. An empty range inserts.
    ///
    /// Segments are split at the boundaries as needed, and `edit.original` is filled in from
    /// the text actually covered, so callers cannot record it wrongly.
    ///
    /// Throws `EditError.protectedSpan` when the replacement would touch text produced by a
    /// layer with more authority than `edit.layer`. That is where "Dictionary > Rule Engine
    /// > LLM" is enforced: a rule author cannot forget it, because the operation fails.
    public mutating func replace(
        _ offsets: Range<Int>,
        with newText: String,
        edit: Edit
    ) throws {
        let total = count
        guard offsets.lowerBound >= 0, offsets.upperBound <= total else {
            throw EditError.outOfBounds(offsets, length: total)
        }

        var rebuilt: [Segment] = []
        var insertedIndex: Int?
        var covered = ""
        var cursor = 0

        func insertOnce() {
            guard insertedIndex == nil else { return }
            insertedIndex = rebuilt.count
            rebuilt.append(Segment(text: newText, edit: edit))
        }

        /// What a run was before it was edited, character for character, when that can be
        /// said: the run is an edit and its origin is as long as it is.
        ///
        /// That is what script conversion leaves, one character for one. Such a run can be
        /// divided and each part keep its own origin. It matters because conversion marks a
        /// run wherever characters changed, with no regard for words, and the dictionary
        /// then takes a word out of the middle: 读奥 became 讀奧, and the dictionary wanted
        /// 奧德賽. Left whole, the origin stayed with 讀 and the title was recorded as made
        /// from 德赛. Every character was accounted for and no change could be read.
        func origin(of segment: Segment, length: Int) -> [Character]? {
            guard let existing = segment.edit, !segment.continuesPrevious else { return nil }
            let original = Array(existing.original)
            return original.count == length ? original : nil
        }

        func piece(_ text: ArraySlice<Character>, of segment: Segment, from origin: [Character]?)
            -> Segment
        {
            var part = Segment(text: String(text), edit: segment.edit)
            if let origin {
                part.edit?.original = String(origin[text.startIndex..<text.endIndex])
            }
            return part
        }

        for segment in segments {
            let chars = Array(segment.text)
            let start = cursor
            let end = cursor + chars.count
            cursor = end

            // A pure insertion lands on a boundary inside or at the end of this segment.
            if offsets.isEmpty {
                // Not on the record of something removed, which has no inside and no end;
                // taking the insertion here would drop the record.
                guard insertedIndex == nil, !chars.isEmpty, offsets.lowerBound >= start,
                    offsets.lowerBound <= end
                else {
                    rebuilt.append(segment)
                    continue
                }
                let local = offsets.lowerBound - start
                // Insertion gravity. A point exactly on a segment boundary is BETWEEN the
                // two runs and belongs to neither, so it is always allowed. A point strictly
                // inside a run is inside it, and the same authority rule applies as for a
                // replacement: a rule may not push a character into the middle of
                // 《奧德賽》. Without this the insertion path would be a hole in the layer
                // priority that replacement carefully closes.
                if local > 0, local < chars.count,
                    let existing = segment.edit, existing.layer > edit.layer
                {
                    throw EditError.protectedSpan(
                        attempted: edit.layer,
                        protectedBy: existing.layer,
                        text: segment.text
                    )
                }
                let divisible =
                    local > 0 && local < chars.count
                    ? origin(of: segment, length: chars.count) : nil
                if local > 0 {
                    var head = piece(chars[0..<local], of: segment, from: divisible)
                    head.continuesPrevious = segment.continuesPrevious
                    rebuilt.append(head)
                }
                insertOnce()
                if local < chars.count {
                    var tail = piece(chars[local...], of: segment, from: divisible)
                    // The head kept this run's origin, so the tail must not repeat it,
                    // unless each has been given its own part of it.
                    tail.continuesPrevious =
                        divisible != nil
                        ? false
                        : (local > 0 ? segment.edit != nil : segment.continuesPrevious)
                    rebuilt.append(tail)
                }
                continue
            }

            // Entirely outside the replaced range.
            if end <= offsets.lowerBound || start >= offsets.upperBound {
                rebuilt.append(segment)
                continue
            }

            let localLower = max(offsets.lowerBound, start) - start
            let localUpper = min(offsets.upperBound, end) - start

            // The record of something removed has no text to protect. Lying strictly inside
            // the range, it is taken up below like any run consumed whole, and what it
            // removed joins the origin of the new edit in its place.
            if !chars.isEmpty, let existing = segment.edit, existing.layer > edit.layer {
                throw EditError.protectedSpan(
                    attempted: edit.layer,
                    protectedBy: existing.layer,
                    text: String(chars[localLower..<localUpper])
                )
            }

            let headSurvives = localLower > 0
            let tailSurvives = localUpper < chars.count
            let divisible =
                headSurvives || tailSurvives ? origin(of: segment, length: chars.count) : nil

            // What the consumed text contributes to the reconstructed recognised text.
            //
            // Untouched text contributes itself. Text that was already an edit contributes
            // its recorded origin. Where the run is only partly consumed and its origin
            // can be divided, the consumed part contributes its own share. Where it cannot,
            // the origin stays whole with the head or tail that survives and the consumed
            // part contributes nothing. Either way an origin is counted once: otherwise
            // splitting an edited run would duplicate it and `original` would no longer
            // reconstruct what was said.
            if segment.edit == nil {
                covered += String(chars[localLower..<localUpper])
            } else if let divisible {
                covered += String(divisible[localLower..<localUpper])
            } else if !headSurvives, !tailSurvives {
                covered += segment.originalText
            }

            if headSurvives {
                var head = piece(chars[0..<localLower], of: segment, from: divisible)
                head.continuesPrevious = segment.continuesPrevious
                rebuilt.append(head)
            }
            insertOnce()
            if tailSurvives {
                var tail = piece(chars[localUpper...], of: segment, from: divisible)
                tail.continuesPrevious =
                    divisible != nil
                    ? false
                    : (headSurvives ? segment.edit != nil : segment.continuesPrevious)
                rebuilt.append(tail)
            }
        }

        // An insertion at the very end of the text has no segment to land inside.
        if offsets.isEmpty, insertedIndex == nil {
            insertOnce()
        }

        if let index = insertedIndex {
            rebuilt[index].edit?.original = covered
        }

        // A run with no text is kept when it is the record of something removed: an
        // edit whose origin is what is no longer there. It used to be dropped with every
        // other empty run, and a rule that took a word out left nothing to show for it:
        // `--explain` said nothing had changed, and `original` no longer gave back what
        // was recognised.
        segments = rebuilt.filter { !$0.text.isEmpty || $0.isRemoval }
    }

    /// Records an edit the system is not confident enough to apply.
    public mutating func suggest(_ offsets: Range<Int>, proposed: String, edit: Edit) {
        suggestions.append(Suggestion(offsets: offsets, proposed: proposed, edit: edit))
    }

    /// Merges neighbouring untouched segments, so repeated editing does not leave the
    /// structure needlessly fragmented.
    public mutating func coalesce() {
        guard !segments.isEmpty else { return }
        var merged: [Segment] = [segments[0]]
        for segment in segments.dropFirst() {
            if merged[merged.count - 1].edit == nil, segment.edit == nil {
                merged[merged.count - 1].text += segment.text
            } else {
                merged.append(segment)
            }
        }
        segments = merged
    }

    // MARK: - Queries for rules

    /// The index of the segment containing a character offset.
    public func segmentIndex(at offset: Int) -> Int? {
        guard offset >= 0 else { return nil }
        var cursor = 0
        for (index, segment) in segments.enumerated() {
            let end = cursor + segment.text.count
            if offset >= cursor, offset < end { return index }
            cursor = end
        }
        return nil
    }

    /// The character offset at which a segment starts.
    public func offset(ofSegment index: Int) -> Int {
        segments.prefix(index).reduce(0) { $0 + $1.text.count }
    }

    /// The segments on either side of a character range, which is what a span-aware rule
    /// condition matches on.
    public func neighbours(of offsets: Range<Int>) -> (before: Segment?, after: Segment?) {
        let before = segmentIndex(at: offsets.lowerBound - 1).map { segments[$0] }
        let after = segmentIndex(at: offsets.upperBound).map { segments[$0] }
        return (before, after)
    }
}

extension AnnotatedText: CustomStringConvertible {
    public var description: String { rendered }
}
