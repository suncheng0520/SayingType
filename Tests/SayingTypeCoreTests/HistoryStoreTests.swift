import Foundation
import Testing

@testable import SayingTypeCore

/// A folder of its own for each test, gone when the test is.
private final class Folder {
    let url: URL

    init() {
        url = FileManager.default.temporaryDirectory
            .appendingPathComponent("sayingtype-history-\(UUID().uuidString)", isDirectory: true)
            .appendingPathComponent("history", isDirectory: true)
    }

    deinit { try? FileManager.default.removeItem(at: url.deletingLastPathComponent()) }

    var file: URL { url.appendingPathComponent(HistoryStore.fileName) }
}

/// Invented sentences, as a person might say them and as an engine writes them. Their dates
/// are never whole seconds, as a real one never is.
private func sentence(_ text: String, recognised: String? = nil, at seconds: TimeInterval = 0)
    -> KeptSentence
{
    KeptSentence(
        date: Date(timeIntervalSince1970: 1_800_000_000.123_456_7 + seconds), text: text,
        recognised: recognised ?? text, reachedCursor: true, engine: "an-engine",
        mode: "correct", profile: "writing", result: AnnotatedText(raw: recognised ?? text))
}

/// The last summary a store gave back, from its own queue.
private final class LastSummary: @unchecked Sendable {
    private let lock = NSLock()
    private var summary = HistoryStore.Summary.none

    var value: HistoryStore.Summary { lock.withLock { summary } }

    func take(_ result: Result<HistoryStore.Summary, any Error>) {
        if case .success(let given) = result { lock.withLock { summary = given } }
    }
}

@Suite("Keeping what was dictated")
struct HistoryStoreTests {

    @Test("a sentence kept is read back as it was, with what was done to it")
    func roundTrip() throws {
        let folder = Folder()
        let pipeline = try Pipeline.load(
            mode: .correct, profile: "writing", dictionaries: ["global", "books", "people"],
            dictionaryDirectory: repositoryRoot.appendingPathComponent("dictionary"),
            ruleDirectory: repositoryRoot.appendingPathComponent("rules"))
        let heard = "我昨天读奥德赛跟鼠疫，我觉得卡缪对荒谬的处理跟异乡人有点不同。"
        let result = try pipeline.run(heard)
        var kept = sentence(result.rendered, recognised: heard)
        kept.result = result
        try HistoryStore.append(kept, to: folder.file)

        let reading = HistoryStore.read(folder.file)
        #expect(reading.sentences == [kept])
        // To the last digit of the date, which is what tells a sentence already in the
        // list from one to put back.
        #expect(reading.sentences.first?.date == kept.date)
        #expect(reading.problem == nil)
        #expect(reading.summary.sentences == 1)
        // What one sentence of an engine that writes Simplified costs, with every edit the
        // conversion made recorded in it: docs/measurements.md has the figure.
        print("one kept sentence: \(reading.summary.bytes) bytes for \(heard.count) characters")
        #expect(reading.summary.bytes < 8_000)
    }

    @Test("lines are added at the end, and the newest are read when fewer are asked for")
    func appends() throws {
        let folder = Folder()
        for index in 0..<5 {
            try HistoryStore.append(sentence("第\(index)句", at: Double(index)), to: folder.file)
        }
        let all = HistoryStore.read(folder.file)
        #expect(all.sentences.map(\.text) == ["第0句", "第1句", "第2句", "第3句", "第4句"])
        let newest = HistoryStore.read(folder.file, newest: 2)
        #expect(newest.sentences.map(\.text) == ["第3句", "第4句"])
        // Every line is counted, whatever is decoded.
        #expect(newest.summary.sentences == 5)
        #expect(newest.summary.bytes == all.summary.bytes)
        #expect(try HistoryStore.lineCount(of: folder.file) == 5)
    }

    @Test("a sentence with a line break in it is still one line")
    func lineBreaks() throws {
        let folder = Folder()
        try HistoryStore.append(sentence("第一行\n第二行"), to: folder.file)
        try HistoryStore.append(sentence("下一句"), to: folder.file)
        #expect(try HistoryStore.lineCount(of: folder.file) == 2)
        #expect(HistoryStore.read(folder.file).sentences.map(\.text) == ["第一行\n第二行", "下一句"])
    }

    @Test("the file and its folder are readable by their owner alone")
    func permissions() throws {
        let folder = Folder()
        try HistoryStore.append(sentence("今天天氣很好"), to: folder.file)
        let manager = FileManager.default
        let fileMode = try manager.attributesOfItem(atPath: folder.file.path)[.posixPermissions]
        let folderMode = try manager.attributesOfItem(atPath: folder.url.path)[.posixPermissions]
        #expect((fileMode as? NSNumber)?.intValue == 0o600)
        #expect((folderMode as? NSNumber)?.intValue == 0o700)
    }

    @Test("a line that cannot be read costs that sentence and no other, and is named")
    func badLine() throws {
        let folder = Folder()
        try HistoryStore.append(sentence("前一句"), to: folder.file)
        let handle = try FileHandle(forWritingTo: folder.file)
        try handle.seekToEnd()
        try handle.write(contentsOf: Data("{\"text\": \"沒寫完\n".utf8))
        try handle.close()
        try HistoryStore.append(sentence("後一句"), to: folder.file)

        let reading = HistoryStore.read(folder.file)
        #expect(reading.sentences.map(\.text) == ["前一句", "後一句"])
        #expect(reading.unreadableLines == 1)
        let problem = try #require(reading.problem)
        #expect(problem.kind == .history)
        #expect(problem.description.hasPrefix("history/\(HistoryStore.fileName)"))
        // Nothing of the line is quoted: it is made of what a person said.
        #expect(!problem.description.contains("沒寫完"))
    }

    @Test("a file that cannot be read at all is named, and nothing is read from it")
    func unreadable() throws {
        let folder = Folder()
        try FileManager.default.createDirectory(at: folder.file, withIntermediateDirectories: true)
        let reading = HistoryStore.read(folder.file)
        #expect(reading.sentences.isEmpty)
        #expect(reading.problem?.kind == .history)
    }

    @Test("with nothing kept there is nothing to read, and no problem")
    func nothingKept() {
        let folder = Folder()
        let reading = HistoryStore.read(folder.file)
        #expect(reading.sentences.isEmpty)
        #expect(reading.problem == nil)
        #expect(reading.summary == .none)
        #expect(!FileManager.default.fileExists(atPath: folder.url.path))
    }

    @Test("past its capacity and a tenth, the oldest are let go down to the capacity")
    func capacity() throws {
        let folder = Folder()
        let store = HistoryStore(directory: folder.url, capacity: 10)
        let last = LastSummary()
        for index in 0..<11 {
            store.keep(sentence("第\(index)句", at: Double(index)), then: last.take)
        }
        store.waitUntilDone()
        #expect(last.value.sentences == 11)
        store.keep(sentence("第11句", at: 11))
        store.waitUntilDone()
        let reading = HistoryStore.read(folder.file)
        #expect(reading.sentences.map(\.text) == (2..<12).map { "第\($0)句" })
        #expect(reading.summary.sentences == 10)
        let mode = try FileManager.default.attributesOfItem(atPath: folder.file.path)[
            .posixPermissions]
        #expect((mode as? NSNumber)?.intValue == 0o600)
    }

    @Test("past its size and a tenth, the oldest are let go until it fits")
    func byteCapacity() throws {
        let folder = Folder()
        let one = try HistoryStore.append(sentence("第0句"), to: folder.file).bytes
        try HistoryStore.delete(folder.file)
        let store = HistoryStore(directory: folder.url, capacity: 100, byteCapacity: one * 4)
        let last = LastSummary()
        for index in 0..<5 {
            store.keep(sentence("第\(index)句", at: Double(index)), then: last.take)
        }
        store.waitUntilDone()
        #expect(last.value.sentences == 4)
        #expect(last.value.bytes <= one * 4)
        #expect(HistoryStore.read(folder.file).sentences.map(\.text) == (1..<5).map { "第\($0)句" })
    }

    @Test("deleting takes the file and the folder, and keeping begins again from nothing")
    func delete() throws {
        let folder = Folder()
        let store = HistoryStore(directory: folder.url)
        store.keep(sentence("要刪掉的句子"))
        store.deleteAll()
        store.waitUntilDone()
        #expect(!FileManager.default.fileExists(atPath: folder.url.path))
        let after = LastSummary()
        store.keep(sentence("之後的句子"), then: after.take)
        store.waitUntilDone()
        #expect(after.value.sentences == 1)
        #expect(HistoryStore.read(folder.file).sentences.map(\.text) == ["之後的句子"])
    }

    @Test("a store that is never asked to keep anything writes nothing")
    func writesOnlyWhenAsked() {
        let folder = Folder()
        let store = HistoryStore(directory: folder.url)
        store.read { _ in }
        store.waitUntilDone()
        #expect(!FileManager.default.fileExists(atPath: folder.url.path))
    }
}

@Suite("Putting kept sentences back in the history")
struct HistoryRestoreTests {

    @Test("kept sentences go behind those already here, oldest last, as far as there is room")
    func restore() {
        var history = DictationHistory(capacity: 4)
        history.add("今天說的", at: sentence("", at: 100).date, reachedCursor: true)
        history.restore([
            sentence("今天說的", at: 100),  // kept in this session: already here
            sentence("昨天說的", at: 50),
            sentence("前天說的", at: 40),
            sentence("大前天說的", at: 30),
            sentence("再早的", at: 20),
        ])
        #expect(history.entries.map(\.text) == ["今天說的", "昨天說的", "前天說的", "大前天說的"])
        #expect(Set(history.entries.map(\.id)).count == 4)
        #expect(history.entries[1].result != nil)
    }

    /// Reported by the review: dates were kept to the second, the sentence's own line read
    /// back a fraction older than it, and it was put in the list twice. Switching keeping
    /// on, off and on again in one session, with nothing put back at launch, did it.
    @Test("a sentence kept in this session and read back is not put in the list twice")
    func notTwice() throws {
        let folder = Folder()
        let now = Date()
        var history = DictationHistory()
        history.add("剛剛說的", at: now, reachedCursor: true)
        var kept = sentence("剛剛說的")
        kept.date = now
        try HistoryStore.append(kept, to: folder.file)
        history.restore(HistoryStore.read(folder.file).sentences.reversed())
        #expect(history.entries.map(\.text) == ["剛剛說的"])
    }
}
