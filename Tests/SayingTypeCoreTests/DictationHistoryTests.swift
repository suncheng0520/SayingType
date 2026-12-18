import Foundation
import Testing

@testable import SayingTypeCore

@Suite("What was dictated lately")
struct DictationHistoryTests {

    private let noon = Date(timeIntervalSince1970: 1_800_000_000)

    @Test("the newest result comes first")
    func newestFirst() {
        var history = DictationHistory()
        history.add("第一句", at: noon, reachedCursor: true)
        history.add("第二句", at: noon.addingTimeInterval(5), reachedCursor: true)
        #expect(history.entries.map(\.text) == ["第二句", "第一句"])
    }

    @Test("a result that did not reach the cursor is remembered as such")
    func remembersWhereItWent() {
        var history = DictationHistory()
        history.add("打進去了", at: noon, reachedCursor: true)
        history.add("只到剪貼簿", at: noon, reachedCursor: false)
        #expect(history.entries.map(\.reachedCursor) == [false, true])
    }

    @Test("nothing is not a result", arguments: ["", "   ", "\n", " \t\n "])
    func emptyIsIgnored(text: String) {
        var history = DictationHistory()
        history.add(text, at: noon, reachedCursor: true)
        #expect(history.entries.isEmpty)
    }

    @Test("the text is kept exactly as it was typed")
    func keptVerbatim() {
        var history = DictationHistory()
        let text = "  我昨天讀《奧德賽》和《鼠疫》，\n第二行。 "
        history.add(text, at: noon, reachedCursor: true)
        #expect(history.entries.first?.text == text)
    }

    @Test("only so many are kept, and the oldest go first")
    func capacity() {
        var history = DictationHistory(capacity: 3)
        for number in 1...5 {
            history.add("第\(number)句", at: noon, reachedCursor: true)
        }
        #expect(history.entries.map(\.text) == ["第5句", "第4句", "第3句"])
    }

    @Test("a capacity that makes no sense still keeps the latest")
    func capacityOfNothing() {
        var history = DictationHistory(capacity: 0)
        history.add("一句", at: noon, reachedCursor: true)
        history.add("兩句", at: noon, reachedCursor: true)
        #expect(history.entries.map(\.text) == ["兩句"])
    }

    @Test("an entry keeps its number while others come and go")
    func stableIdentifiers() throws {
        var history = DictationHistory(capacity: 2)
        history.add("甲", at: noon, reachedCursor: true)
        let first = try #require(history.entries.first?.id)
        history.add("乙", at: noon, reachedCursor: true)
        #expect(history.entry(id: first)?.text == "甲")

        // Pushed out by a third, the number finds nothing, and is not given to another.
        history.add("丙", at: noon, reachedCursor: true)
        #expect(history.entry(id: first) == nil)
        #expect(Set(history.entries.map(\.id)).count == 2)
        #expect(!history.entries.map(\.id).contains(first))
    }

    @Test("numbers are not reused after the history is cleared")
    func clearing() throws {
        var history = DictationHistory()
        history.add("甲", at: noon, reachedCursor: true)
        let old = try #require(history.entries.first?.id)
        history.clear()
        #expect(history.entries.isEmpty)
        history.add("乙", at: noon, reachedCursor: true)
        #expect(history.entries.first?.id != old)
        #expect(history.entry(id: old) == nil)
    }

    // MARK: - A line in a menu

    @Test("text that fits is shown whole")
    func fits() {
        #expect(DictationHistory.beginning(of: "我昨天讀《奧德賽》", columns: 18) == "我昨天讀《奧德賽》")
        #expect(DictationHistory.beginning(of: "", columns: 10) == "")
    }

    @Test("text that does not fit keeps its beginning, with a mark to say so")
    func keepsTheBeginning() {
        // Twelve columns hold five Han characters and the mark.
        #expect(DictationHistory.beginning(of: "一二三四五六七八九十", columns: 12) == "一二三四五…")
        #expect(DictationHistory.beginning(of: "abcdefghij", columns: 6) == "abcd…")
    }

    @Test("line breaks become spaces, and no space is left before the mark")
    func lineBreaks() {
        #expect(DictationHistory.beginning(of: "第一行\n第二行", columns: 20) == "第一行 第二行")
        #expect(DictationHistory.beginning(of: "\n 開頭有空白", columns: 20) == "開頭有空白")
        #expect(DictationHistory.beginning(of: "hello world again", columns: 8) == "hello…")
    }

    @Test(
        "the line never takes more room than it was given",
        arguments: [1, 2, 3, 7, 12, 40])
    func neverOverflows(columns: Int) {
        let text = "我在用 Ollama 跑本地模型，也試過 WhisperKit 跟 ComfyUI。"
        let shown = DictationHistory.beginning(of: text, columns: columns)
        let width = shown.reduce(0) { $0 + LivePreview.columns(of: $1) }
        // The mark is counted as two columns, whatever the font makes of it.
        #expect(width + (shown.hasSuffix("…") ? 1 : 0) <= max(columns, 2))
    }

    @Test("no room at all shows nothing")
    func noRoom() {
        #expect(DictationHistory.beginning(of: "任何文字", columns: 0) == "")
    }
}
