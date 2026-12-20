import Foundation

/// What was done to one sentence, sorted for a person to read.
///
/// A sentence from an engine that writes Simplified has a dozen edits before anything
/// worth looking at has happened: every converted run, every comma, every space beside an
/// English word. Listed one by one they bury the two that matter, the name the dictionary
/// put right and the word a rule changed. So the edits that are the same every time are
/// counted, and the ones that were decisions are listed.
public struct ChangeSummary: Sendable, Equatable {

    public struct Change: Sendable, Equatable {
        /// What was there, and what is there now.
        public var original: String
        public var written: String
        public var layer: Layer
        /// The dictionary category or the rule's identifier.
        public var source: String?
        /// True when the dictionary went by how the word sounds and not by how it was
        /// written. Those are the changes that can be wrong, so they are worth telling
        /// apart.
        public var bySound: Bool

        public init(
            original: String, written: String, layer: Layer, source: String? = nil,
            bySound: Bool = false
        ) {
            self.original = original
            self.written = written
            self.layer = layer
            self.source = source
            self.bySound = bySound
        }
    }

    /// The edits that are made the same way in every sentence.
    public enum Routine: String, Sendable, CaseIterable {
        /// Simplified characters written as Traditional.
        case script
        /// Half-width marks made full-width, and the full stop left off the end where
        /// that was asked for.
        case punctuation
        /// Spaces added or taken out.
        case spacing

        /// Rules are told apart by how their identifiers begin, which is how the shipped
        /// files name them. A person's own rule is never routine: they wrote it to change
        /// a word.
        static func of(_ edit: Edit) -> Routine? {
            switch edit.layer {
            case .script: return .script
            case .rule:
                guard let rule = edit.ruleID else { return nil }
                if rule.hasPrefix("punctuation.") { return .punctuation }
                if rule.hasPrefix("spacing.") || rule.hasPrefix("whitespace.") { return .spacing }
                return nil
            case .asr, .dictionary, .llm: return nil
            }
        }
    }

    /// In the order they stand in the sentence.
    public var changes: [Change] = []
    public var routine: [Routine: Int] = [:]
    /// What the system thought of doing and did not.
    public var suggestions: [Change] = []

    public var isEmpty: Bool { changes.isEmpty && routine.isEmpty && suggestions.isEmpty }

    public init(_ text: AnnotatedText) {
        for segment in text.segments where segment.isChange {
            guard let edit = segment.edit else { continue }
            if let kind = Routine.of(edit) {
                routine[kind, default: 0] += 1
            } else {
                var bySound = false
                if case .phonetic = edit.certainty { bySound = true }
                changes.append(
                    Change(
                        original: edit.original, written: segment.text, layer: edit.layer,
                        source: edit.layer == .dictionary ? edit.category : edit.ruleID,
                        bySound: bySound))
            }
        }
        suggestions = text.suggestions.map {
            Change(
                original: $0.edit.original, written: $0.proposed, layer: $0.edit.layer,
                source: $0.edit.category ?? $0.edit.ruleID)
        }
    }
}
