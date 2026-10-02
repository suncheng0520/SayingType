import Foundation

/// Converts Simplified Chinese to Traditional.
///
/// This is not optional tidying. Measured on real recognition output, Whisper mixes
/// Simplified characters into otherwise Traditional text (`也試過` came back as `也是过`,
/// and `奧德賽` as `奥德塞`), and one model returned entirely Simplified text. The
/// dictionaries and rules are written in Traditional only, so anything downstream of this
/// stage can assume Traditional and stop worrying about it.
///
/// The conversion is ICU's, reached through `CFStringTransform`, so it costs no dependency
/// and no bundled data. ICU converts the script but not the vocabulary: it returns
/// mainland wording such as `軟件`, `網絡` and `視頻`. Taiwan wording is left to the
/// dictionary layer, where it is structurally just alias-to-canonical mapping.
public struct ScriptNormalizer: Sendable {

    public enum Direction: Sendable {
        case simplifiedToTraditional
        case traditionalToSimplified

        var transformIdentifier: String {
            switch self {
            case .simplifiedToTraditional: "Simplified-Traditional"
            case .traditionalToSimplified: "Traditional-Simplified"
            }
        }
    }

    public let direction: Direction

    public init(direction: Direction = .simplifiedToTraditional) {
        self.direction = direction
    }

    /// Converts a string, or returns it unchanged if the transform is unavailable.
    public func convert(_ input: String) -> String {
        guard !input.isEmpty else { return input }
        let mutable = NSMutableString(string: input) as CFMutableString
        let applied = CFStringTransform(
            mutable,
            nil,
            direction.transformIdentifier as CFString,
            false
        )
        return applied ? (mutable as String) : input
    }

    /// Applies conversion to an annotated text, recording each converted run.
    ///
    /// Only the characters that actually change are recorded, so a sentence that was already
    /// Traditional passes through with no edits at all and nothing to explain to the user.
    ///
    /// The conversion is applied to the whole string rather than character by character,
    /// because ICU's transform is allowed to consider context. When it returns a string of a
    /// different length the per-run diff would be unreliable, so the whole text is replaced
    /// as a single edit instead.
    public func normalize(_ input: AnnotatedText) throws -> AnnotatedText {
        let source = input.rendered
        let converted = convert(source)
        guard converted != source else { return input }

        var output = input
        let sourceCharacters = Array(source)
        let convertedCharacters = Array(converted)

        guard sourceCharacters.count == convertedCharacters.count else {
            try output.replace(
                0..<sourceCharacters.count,
                with: converted,
                edit: Edit(layer: .script, ruleID: "script.\(direction.transformIdentifier)")
            )
            return output
        }

        // Collect the runs that differ, then apply them from the end so earlier offsets stay
        // valid as later ones are rewritten.
        var runs: [Range<Int>] = []
        var index = 0
        while index < sourceCharacters.count {
            guard sourceCharacters[index] != convertedCharacters[index] else {
                index += 1
                continue
            }
            let start = index
            while index < sourceCharacters.count,
                sourceCharacters[index] != convertedCharacters[index]
            {
                index += 1
            }
            runs.append(start..<index)
        }

        for run in runs.reversed() {
            let replacement = String(convertedCharacters[run])
            do {
                try output.replace(
                    run,
                    with: replacement,
                    edit: Edit(layer: .script, ruleID: "script.\(direction.transformIdentifier)")
                )
            } catch AnnotatedText.EditError.protectedSpan {
                // A higher-authority layer already decided this run. Script conversion is
                // the lowest-authority text change there is, so it yields rather than fails.
                continue
            }
        }
        return output
    }

    public func normalize(_ raw: String) throws -> AnnotatedText {
        try normalize(AnnotatedText(raw: raw))
    }
}
