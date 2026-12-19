import Foundation
import Testing

@testable import SayingTypeCore

private let raw = "我昨天讀奧德賽跟鼠疫"

private func dictionaryEdit(_ category: String) -> Edit {
    Edit(layer: .dictionary, category: category)
}

private func ruleEdit(_ id: String) -> Edit {
    Edit(layer: .rule, ruleID: id)
}

@Suite("AnnotatedText")
struct AnnotatedTextTests {

    @Test("a fresh value renders and reconstructs as the input")
    func identity() {
        let text = AnnotatedText(raw: raw)
        #expect(text.rendered == raw)
        #expect(text.original == raw)
        #expect(text.count == raw.count)
        #expect(text.segments.count == 1)
    }

    @Test("replacing a run updates the rendering and keeps the original recoverable")
    func singleReplacement() throws {
        var text = AnnotatedText(raw: raw)
        try text.replace(4..<7, with: "《奧德賽》", edit: dictionaryEdit("books"))
        #expect(text.rendered == "我昨天讀《奧德賽》跟鼠疫")
        #expect(text.original == raw)
        #expect(text.segments.contains { $0.category == "books" })
    }

    @Test("several replacements compose without losing the original")
    func multipleReplacements() throws {
        var text = AnnotatedText(raw: raw)
        // Right to left, so earlier offsets stay valid while editing.
        try text.replace(8..<10, with: "《鼠疫》", edit: dictionaryEdit("books"))
        try text.replace(7..<8, with: "和", edit: ruleEdit("conjunction-between-titles"))
        try text.replace(4..<7, with: "《奧德賽》", edit: dictionaryEdit("books"))
        #expect(text.rendered == "我昨天讀《奧德賽》和《鼠疫》")
        #expect(text.original == raw)
    }

    @Test("splitting an already edited run does not duplicate its origin")
    func splittingAnEditedRun() throws {
        var text = AnnotatedText(raw: raw)
        try text.replace(4..<7, with: "《奧德賽》", edit: dictionaryEdit("books"))
        #expect(text.original == raw)

        // Edit inside the run that the dictionary just produced, at the same authority.
        // The naive implementation records the origin on both halves and reconstructs
        // "我昨天讀奧德賽奧德賽跟鼠疫".
        try text.replace(5..<6, with: "X", edit: dictionaryEdit("books"))
        #expect(text.rendered == "我昨天讀《X德賽》跟鼠疫")
        #expect(text.original == raw)
    }

    @Test("consuming an entire edited run carries its origin forward")
    func replacingAWholeEditedRun() throws {
        var text = AnnotatedText(raw: raw)
        try text.replace(4..<7, with: "《奧德賽》", edit: dictionaryEdit("books"))
        try text.replace(4..<9, with: "《奧狄賽》", edit: dictionaryEdit("books"))
        #expect(text.rendered == "我昨天讀《奧狄賽》跟鼠疫")
        #expect(text.original == raw)
    }

    @Test("a replacement spanning several segments keeps the original intact")
    func spanningReplacement() throws {
        var text = AnnotatedText(raw: raw)
        try text.replace(4..<7, with: "《奧德賽》", edit: dictionaryEdit("books"))
        try text.replace(8..<10, with: "《鼠疫》", edit: dictionaryEdit("books"))
        try text.replace(0..<text.count, with: "全新", edit: dictionaryEdit("books"))
        #expect(text.rendered == "全新")
        #expect(text.original == raw)
    }

    // MARK: - Layer authority

    @Test("a rule may not edit what the dictionary produced")
    func ruleCannotTouchDictionarySpan() throws {
        var text = AnnotatedText(raw: raw)
        try text.replace(4..<7, with: "《奧德賽》", edit: dictionaryEdit("books"))
        #expect(throws: AnnotatedText.EditError.self) {
            try text.replace(5..<6, with: "X", edit: ruleEdit("punctuation"))
        }
        #expect(text.rendered == "我昨天讀《奧德賽》跟鼠疫")
    }

    @Test("the language model may not edit what a rule produced")
    func llmCannotTouchRuleSpan() throws {
        var text = AnnotatedText(raw: raw)
        try text.replace(7..<8, with: "和", edit: ruleEdit("conjunction"))
        #expect(throws: AnnotatedText.EditError.self) {
            try text.replace(7..<8, with: "與", edit: Edit(layer: .llm))
        }
    }

    @Test("the dictionary may edit recognised text and rule output")
    func higherAuthorityMayEditLower() throws {
        var text = AnnotatedText(raw: raw)
        try text.replace(7..<8, with: "和", edit: ruleEdit("conjunction"))
        try text.replace(7..<8, with: "與", edit: dictionaryEdit("general"))
        #expect(text.rendered == "我昨天讀奧德賽與鼠疫")
        #expect(text.original == raw)
    }

    // MARK: - Insertion

    @Test("an empty range inserts without consuming anything")
    func insertion() throws {
        var text = AnnotatedText(raw: raw)
        try text.replace(10..<10, with: "。", edit: ruleEdit("terminal-punctuation"))
        #expect(text.rendered == raw + "。")
        #expect(text.original == raw)
    }

    @Test("insertion in the middle splits the surrounding run cleanly")
    func insertionInMiddle() throws {
        var text = AnnotatedText(raw: raw)
        try text.replace(3..<3, with: "，", edit: ruleEdit("comma"))
        #expect(text.rendered == "我昨天，讀奧德賽跟鼠疫")
        #expect(text.original == raw)
    }

    @Test("inserting inside an edited run keeps the origin counted once")
    func insertionInsideEditedRun() throws {
        var text = AnnotatedText(raw: raw)
        try text.replace(4..<7, with: "《奧德賽》", edit: dictionaryEdit("books"))
        try text.replace(6..<6, with: "·", edit: dictionaryEdit("books"))
        #expect(text.rendered == "我昨天讀《奧·德賽》跟鼠疫")
        #expect(text.original == raw)
    }

    @Test("a rule may not insert into the middle of a dictionary span")
    func insertionIntoProtectedSpanIsRefused() throws {
        var text = AnnotatedText(raw: raw)
        try text.replace(4..<7, with: "《奧德賽》", edit: dictionaryEdit("books"))
        #expect(throws: AnnotatedText.EditError.self) {
            try text.replace(6..<6, with: "，", edit: ruleEdit("comma"))
        }
        #expect(text.rendered == "我昨天讀《奧德賽》跟鼠疫")
    }

    @Test("insertion exactly on a span boundary belongs to neither side and is allowed")
    func insertionAtSpanBoundaryIsAllowed() throws {
        var text = AnnotatedText(raw: raw)
        try text.replace(4..<7, with: "《奧德賽》", edit: dictionaryEdit("books"))
        let spanStart = 4
        let spanEnd = spanStart + "《奧德賽》".count

        var before = text
        try before.replace(spanStart..<spanStart, with: "「", edit: ruleEdit("open"))
        #expect(before.rendered == "我昨天讀「《奧德賽》跟鼠疫")

        var after = text
        try after.replace(spanEnd..<spanEnd, with: "」", edit: ruleEdit("close"))
        #expect(after.rendered == "我昨天讀《奧德賽》」跟鼠疫")
        #expect(after.original == raw)
    }

    @Test("a replacement covering two protected spans is refused whole")
    func replacementAcrossTwoProtectedSpans() throws {
        var text = AnnotatedText(raw: raw)
        try text.replace(8..<10, with: "《鼠疫》", edit: dictionaryEdit("books"))
        try text.replace(4..<7, with: "《奧德賽》", edit: dictionaryEdit("books"))
        let before = text.rendered
        #expect(throws: AnnotatedText.EditError.self) {
            try text.replace(4..<text.count, with: "x", edit: ruleEdit("wipe"))
        }
        #expect(text.rendered == before, "a refused edit must leave the text untouched")
    }

    // MARK: - Queries

    @Test("neighbours report the runs on either side, which is what rules match on")
    func neighbourQuery() throws {
        var text = AnnotatedText(raw: raw)
        try text.replace(8..<10, with: "《鼠疫》", edit: dictionaryEdit("books"))
        try text.replace(4..<7, with: "《奧德賽》", edit: dictionaryEdit("books"))
        // 跟 now sits between the two titles.
        let offset = text.rendered.distance(
            from: text.rendered.startIndex,
            to: text.rendered.firstIndex(of: "跟")!
        )
        let (before, after) = text.neighbours(of: offset..<(offset + 1))
        #expect(before?.category == "books")
        #expect(after?.category == "books")
    }

    @Test("out of bounds offsets are rejected")
    func bounds() {
        var text = AnnotatedText(raw: raw)
        #expect(throws: AnnotatedText.EditError.self) {
            try text.replace(0..<99, with: "x", edit: ruleEdit("r"))
        }
    }

    // MARK: - Suggestions

    @Test("a suggestion is recorded without changing the text")
    func suggestionsDoNotEdit() {
        var text = AnnotatedText(raw: raw)
        text.suggest(
            8..<10, proposed: "《鼠疫》",
            edit: Edit(
                layer: .dictionary, category: "books", certainty: .suggested(score: 0.71)
            ))
        #expect(text.rendered == raw)
        #expect(text.suggestions.count == 1)
        #expect(text.suggestions[0].edit.certainty.isSilentlyApplicable == false)
    }

    @Test("certainty decides whether an edit may be written silently")
    func certaintyPolicy() {
        #expect(Certainty.exact.isSilentlyApplicable)
        #expect(Certainty.phonetic(score: 0.9).isSilentlyApplicable)
        #expect(!Certainty.suggested(score: 0.9).isSilentlyApplicable)
    }

    // MARK: - Housekeeping

    @Test("coalescing merges untouched neighbours but keeps edited runs separate")
    func coalescing() throws {
        var text = AnnotatedText(raw: raw)
        try text.replace(4..<7, with: "《奧德賽》", edit: dictionaryEdit("books"))
        try text.replace(4..<9, with: "奧德賽", edit: dictionaryEdit("books"))
        text.coalesce()
        #expect(text.rendered == raw)
        #expect(text.original == raw)
    }

    @Test("round trips through Codable")
    func codableRoundTrip() throws {
        var text = AnnotatedText(raw: raw)
        try text.replace(4..<7, with: "《奧德賽》", edit: dictionaryEdit("books"))
        text.suggest(
            8..<10, proposed: "《鼠疫》",
            edit: Edit(
                layer: .dictionary, category: "books", certainty: .phonetic(score: 0.82)
            ))
        let data = try JSONEncoder().encode(text)
        let decoded = try JSONDecoder().decode(AnnotatedText.self, from: data)
        #expect(decoded == text)
        #expect(decoded.rendered == text.rendered)
        #expect(decoded.original == raw)
    }

    @Test("a character-for-character edit divides, and each part keeps what it came from")
    func dividingAnAlignedEdit() throws {
        // Conversion marks a run where characters changed, with no regard for words, and
        // the dictionary then wants a word from the middle of it.
        var text = AnnotatedText(raw: "我读奥德赛记")
        try text.replace(1..<6, with: "讀奧德賽記", edit: Edit(layer: .script))
        try text.replace(2..<5, with: "《奧德賽》", edit: dictionaryEdit("books"))
        #expect(text.rendered == "我讀《奧德賽》記")
        #expect(text.original == "我读奥德赛记")

        let changes = text.segments.filter(\.isChange)
        #expect(changes.map(\.text) == ["讀", "《奧德賽》", "記"])
        #expect(changes.map { $0.edit?.original } == ["读", "奥德赛", "记"])
        #expect(changes.map { $0.edit?.layer } == [.script, .dictionary, .script])
    }

    @Test("a part of such an edit that did not change is not a change")
    func anUnchangedPartIsNotAChange() throws {
        var text = AnnotatedText(raw: "看了奥德赛")
        // 看了 is the same in both scripts and was inside the run all the same.
        try text.replace(0..<5, with: "看了奧德賽", edit: Edit(layer: .script))
        try text.replace(2..<5, with: "《奧德賽》", edit: dictionaryEdit("books"))
        #expect(text.original == "看了奥德赛")
        #expect(text.segments.filter(\.isChange).map(\.text) == ["《奧德賽》"])
        #expect(text.segments.first?.edit?.original == "看了")
    }

    @Test("inserting inside a character-for-character edit divides it the same way")
    func insertingInsideAnAlignedEdit() throws {
        var text = AnnotatedText(raw: "读书记录")
        try text.replace(0..<4, with: "讀書記錄", edit: Edit(layer: .script))
        try text.replace(2..<2, with: "，", edit: ruleEdit("comma"))
        #expect(text.rendered == "讀書，記錄")
        #expect(text.original == "读书记录")
        #expect(text.segments.map { $0.edit?.original } == ["读书", "", "记录"])
        #expect(text.segments.map(\.continuesPrevious) == [false, false, false])
    }

    @Test("an edit that changed the length cannot be divided, and stays whole with what is left")
    func anUnalignedEditStaysWhole() throws {
        var text = AnnotatedText(raw: raw)
        try text.replace(4..<7, with: "《奧德賽》", edit: dictionaryEdit("books"))
        try text.replace(5..<6, with: "X", edit: dictionaryEdit("books"))
        // Nothing says which of 奧德賽 became which of 《奧德賽》, so nothing is guessed.
        #expect(text.segments.map(\.originalText) == ["我昨天讀", "奧德賽", "", "", "跟鼠疫"])
    }

    @Test("comparing layers compares authority, not pipeline position")
    func layerAuthority() {
        // Dictionary > Rule Engine > LLM, with the raw material at the bottom.
        #expect(Layer.dictionary > Layer.rule)
        #expect(Layer.rule > Layer.llm)
        #expect(Layer.llm > Layer.script)
        #expect(Layer.script > Layer.asr)
        // The LLM runs last in the pipeline and still has the least right to overwrite.
        #expect(Layer.llm < Layer.dictionary)
    }
}
