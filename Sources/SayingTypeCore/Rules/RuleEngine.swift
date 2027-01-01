import Foundation

/// Applies the rule set to annotated text.
///
/// Rules run once each, in file order: those that say they come before the dictionary in
/// `prepare`, and all the others in `apply`. That makes the result deterministic and
/// guarantees termination without a fixed-point loop. Whether the set as a whole is
/// idempotent is then a property of the rules themselves, which `verifyIdempotent` checks
/// and the test suite asserts, rather than something the engine papers over by iterating.
public struct RuleEngine: Sendable {
    public let ruleSet: RuleSet

    public init(ruleSet: RuleSet) {
        self.ruleSet = ruleSet
    }

    struct Candidate {
        var offsets: Range<Int>
        var replacement: String
    }

    /// Applies the rules that come before the dictionary.
    ///
    /// - Parameter terms: where the dictionary finds something in a text. What it finds in
    ///   the text as it was heard is its own, and a match that touches any of that is left
    ///   for it. Without this a term somebody listed letter by letter, as the engine once
    ///   wrote it, would be joined before the dictionary saw it and never found again.
    public func prepare(
        _ input: AnnotatedText,
        sparing terms: (String) -> [Range<Int>] = { _ in [] }
    ) throws -> AnnotatedText {
        var output = input
        for rule in ruleSet.active where rule.beforeDictionary {
            output = try apply(rule, to: output, sparing: terms)
        }
        return output
    }

    /// Applies the rules that come after the dictionary, which is nearly all of them.
    public func apply(_ input: AnnotatedText) throws -> AnnotatedText {
        var output = input
        for rule in ruleSet.active where !rule.beforeDictionary {
            output = try apply(rule, to: output)
        }
        return output
    }

    public func apply(_ raw: String) throws -> AnnotatedText {
        try apply(AnnotatedText(raw: raw))
    }

    func apply(
        _ rule: Rule,
        to input: AnnotatedText,
        sparing terms: (String) -> [Range<Int>] = { _ in [] }
    ) throws -> AnnotatedText {
        let text = input.rendered
        var candidates = try candidates(for: rule, in: text)
            .filter { satisfiesConditions(rule, at: $0.offsets, in: input, text: text) }
        guard !candidates.isEmpty else { return input }
        let spared = terms(text)
        candidates.removeAll { candidate in
            spared.contains { $0.overlaps(candidate.offsets) }
        }

        var output = input
        let characters = Array(text)
        // From the end backwards, so earlier offsets stay valid.
        for candidate in candidates.reversed() {
            guard let change = Self.change(in: candidate, of: characters) else { continue }
            do {
                try output.replace(
                    change.offsets,
                    with: change.replacement,
                    edit: Edit(layer: .rule, ruleID: rule.id)
                )
            } catch AnnotatedText.EditError.protectedSpan {
                // The dictionary owns this text. Rules never overrule it, so skip quietly:
                // the condition system is advisory, this is the hard guarantee.
                continue
            }
        }
        return output
    }

    /// The part of a match that its replacement changes, or nil when it changes nothing.
    ///
    /// A rule that corrects a word only in some company has to match the company:
    /// `(明天)在(見)` to `$1再$2`. What it matches is five characters and what it changes
    /// is one. Replacing all five would record 明天 and 見 as this rule's work, and would
    /// be refused outright when either was a dictionary term, since a rule may not edit
    /// one, so the correction would silently not happen in exactly the sentences where
    /// the dictionary had been at work. So what the match and its replacement share at
    /// the start and at the end is left where it is, and only the rest is an edit.
    ///
    /// Conditions are still judged on the whole match, which is what the rule's author
    /// was looking at.
    static func change(in candidate: Candidate, of characters: [Character]) -> Candidate? {
        let old = Array(characters[candidate.offsets])
        let new = Array(candidate.replacement)
        var head = 0
        while head < old.count, head < new.count, old[head] == new[head] { head += 1 }
        var tail = 0
        while tail < old.count - head, tail < new.count - head,
            old[old.count - 1 - tail] == new[new.count - 1 - tail]
        {
            tail += 1
        }
        guard head + tail < max(old.count, new.count) else { return nil }
        return Candidate(
            offsets: (candidate.offsets.lowerBound + head)..<(candidate.offsets.upperBound - tail),
            replacement: String(new[head..<(new.count - tail)])
        )
    }

    private func candidates(for rule: Rule, in text: String) throws -> [Candidate] {
        let found = try matches(for: rule, in: text)
        guard let table = rule.translate, !found.isEmpty else { return found }
        // What each match becomes is read off its own characters, not off a template.
        let characters = Array(text)
        return found.map { candidate in
            Candidate(
                offsets: candidate.offsets,
                replacement: Self.translated(characters[candidate.offsets], by: table))
        }
    }

    /// Each character written as the table says, and as it was where the table is silent.
    static func translated(_ characters: some Sequence<Character>, by table: [String: String])
        -> String
    {
        var written = ""
        for character in characters {
            written += table[String(character)] ?? String(character)
        }
        return written
    }

    private func matches(for rule: Rule, in text: String) throws -> [Candidate] {
        if let literal = rule.match.literal, !literal.isEmpty {
            return literalCandidates(literal, replacement: rule.replace, in: text)
        }
        if let pattern = rule.match.regex, !pattern.isEmpty {
            return try regexCandidates(pattern, template: rule.replace, in: text)
        }
        return []
    }

    private func literalCandidates(
        _ literal: String,
        replacement: String,
        in text: String
    ) -> [Candidate] {
        let characters = Array(text)
        let needle = Array(literal)
        guard !needle.isEmpty, needle.count <= characters.count else { return [] }
        var found: [Candidate] = []
        var index = 0
        while index <= characters.count - needle.count {
            if Array(characters[index..<(index + needle.count)]) == needle {
                found.append(
                    Candidate(
                        offsets: index..<(index + needle.count),
                        replacement: replacement
                    ))
                index += needle.count
            } else {
                index += 1
            }
        }
        return found
    }

    private func regexCandidates(
        _ pattern: String,
        template: String,
        in text: String
    ) throws -> [Candidate] {
        let regex = try NSRegularExpression(pattern: pattern)
        let full = NSRange(text.startIndex..., in: text)
        return regex.matches(in: text, range: full).compactMap { match in
            guard let range = Range(match.range, in: text) else { return nil }
            let lower = text.distance(from: text.startIndex, to: range.lowerBound)
            let upper = text.distance(from: text.startIndex, to: range.upperBound)
            let replacement = regex.replacementString(
                for: match,
                in: text,
                offset: 0,
                template: template
            )
            return Candidate(offsets: lower..<upper, replacement: replacement)
        }
    }

    // MARK: - Conditions

    func satisfiesConditions(
        _ rule: Rule,
        at offsets: Range<Int>,
        in annotated: AnnotatedText,
        text: String
    ) -> Bool {
        guard let conditions = rule.when else { return true }
        if let pattern = conditions.unlessWholeText, Self.whole(text, matches: pattern) {
            return false
        }
        let characters = Array(text)
        let (leftSegment, rightSegment) = annotated.neighbours(of: offsets)
        let leftCharacter = offsets.lowerBound > 0 ? characters[offsets.lowerBound - 1] : nil
        let rightCharacter =
            offsets.upperBound < characters.count
            ? characters[offsets.upperBound]
            : nil

        if conditions.betweenSameCategorySpans == true {
            guard let left = leftSegment?.category,
                let right = rightSegment?.category,
                left == right
            else { return false }
        }
        if let condition = conditions.left,
            !matches(condition, character: leftCharacter, segment: leftSegment, side: .left)
        {
            return false
        }
        if let condition = conditions.right,
            !matches(condition, character: rightCharacter, segment: rightSegment, side: .right)
        {
            return false
        }
        return true
    }

    /// Whether the text from its first character to its last matches the pattern. A
    /// pattern that cannot be read matches nothing; a file with one is refused when it is
    /// loaded.
    static func whole(_ text: String, matches pattern: String) -> Bool {
        guard let regex = try? NSRegularExpression(pattern: "\\A(?:\(pattern))\\z") else {
            return false
        }
        let full = NSRange(text.startIndex..., in: text)
        return regex.firstMatch(in: text, range: full) != nil
    }

    private enum Side { case left, right }

    private func matches(
        _ condition: NeighbourCondition,
        character: Character?,
        segment: Segment?,
        side: Side
    ) -> Bool {
        if let script = condition.script, ScriptClass.of(character) != script {
            return false
        }
        if let category = condition.category, segment?.category != category {
            return false
        }
        if condition.anyCategory == true, segment?.category == nil {
            return false
        }
        if let literal = condition.literal {
            guard let text = segment?.text else { return false }
            switch side {
            case .left: if !text.hasSuffix(literal) { return false }
            case .right: if !text.hasPrefix(literal) { return false }
            }
        }
        return true
    }

    // MARK: - Diagnostics

    /// Whether applying the rule set to its own output changes anything.
    ///
    /// A rule set that is not idempotent turns a dictation tool into a loop, and the failure
    /// is easy to introduce by accident: a rule that rewrites `,` to `，` between Han
    /// characters is fine, but one that also matches its own output is not. The test suite
    /// asserts this over the shipped rule files and over every acceptance fixture.
    public func verifyIdempotent(on input: AnnotatedText) throws -> Bool {
        let once = try apply(prepare(input))
        let twice = try apply(prepare(once))
        return once.rendered == twice.rendered
    }

    /// Rules that changed the text, for the "what changed" view and for debugging.
    public func explain(_ input: AnnotatedText) throws -> [(
        rule: Rule, before: String, after: String
    )] {
        var current = input
        var steps: [(Rule, String, String)] = []
        let active = ruleSet.active
        // In the order they run.
        for rule in active.filter(\.beforeDictionary) + active.filter({ !$0.beforeDictionary }) {
            let before = current.rendered
            current = try apply(rule, to: current)
            if current.rendered != before {
                steps.append((rule, before, current.rendered))
            }
        }
        return steps.map { (rule: $0.0, before: $0.1, after: $0.2) }
    }
}
