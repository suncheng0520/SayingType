import Foundation
import Testing

@testable import SayingTypeCore

private let shippedRules = repositoryRoot.appendingPathComponent("rules")
private let shippedDictionary = repositoryRoot.appendingPathComponent("dictionary")

/// A person's own dictionary folder that is gone when the test is.
private final class DictionaryFolder {
    let url: URL

    init(_ files: [String: String] = [:]) throws {
        url = FileManager.default.temporaryDirectory
            .appendingPathComponent("sayingtype-taught-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        for (name, text) in files {
            let file = url.appendingPathComponent(name)
            try FileManager.default.createDirectory(
                at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            try text.write(to: file, atomically: true, encoding: .utf8)
        }
    }

    deinit { try? FileManager.default.removeItem(at: url) }

    func pipeline() throws -> Pipeline {
        try Pipeline.load(
            mode: .correct, profile: "writing", dictionaries: ["global", "books", "people"],
            dictionaryDirectory: shippedDictionary, ruleDirectory: shippedRules,
            userDictionaryDirectory: url)
    }

    var taughtFile: String {
        get throws { try String(contentsOf: TaughtTerms.file(in: url), encoding: .utf8) }
    }
}

private func teach(
    _ heard: String, _ meant: String, knowing dictionary: TermDictionary = TermDictionary()
) throws -> TaughtTerms.Lesson {
    try TaughtTerms.lesson(heard: heard, meant: meant, knowing: dictionary).get()
}

@Suite("An entry that only adds aliases")
struct ExtendingEntryTests {

    private let odyssey = DictionaryEntry(
        canonical: "《奧德賽》", aliases: ["奧德賽"], notFollowedBy: ["號"], note: "Homer",
        category: "books")

    @Test("the term keeps its category, its conditions and the aliases it had")
    func addsAnAlias() throws {
        var dictionary = TermDictionary(entries: [odyssey])
        dictionary.merge(
            TermDictionary(entries: [
                DictionaryEntry(
                    canonical: "《奧德賽》", aliases: ["奧德薩"], category: "taught", extends: true)
            ]))
        let term = try #require(dictionary.entry(for: "奧德薩"))
        #expect(term.category == "books")
        #expect(term.aliases == ["奧德賽", "奧德薩"])
        #expect(term.notFollowedBy == ["號"])
        #expect(term.note == "Homer")
        #expect(dictionary.entries.count == 1)
    }

    @Test("declaring a term again still replaces it")
    func redeclaringReplaces() throws {
        var dictionary = TermDictionary(entries: [odyssey])
        dictionary.merge(
            TermDictionary(entries: [
                DictionaryEntry(canonical: "《奧德賽》", aliases: ["奧德薩"], category: "books")
            ]))
        #expect(dictionary.entry(for: "奧德薩")?.aliases == ["奧德薩"])
        #expect(dictionary.entry(for: "奧德賽") == nil)
    }

    @Test("with no such term anywhere, it is an entry like any other")
    func nothingToExtend() throws {
        var dictionary = TermDictionary(entries: [odyssey])
        dictionary.merge(
            TermDictionary(entries: [
                DictionaryEntry(
                    canonical: "伊利亞德", aliases: ["伊里亞德"], category: "taught", extends: true)
            ]))
        #expect(dictionary.entry(for: "伊里亞德")?.canonical == "伊利亞德")
        #expect(dictionary.entry(for: "伊里亞德")?.category == "taught")
        #expect(dictionary.entries.count == 2)
    }

    @Test("an alias taught last wins over an older entry that claimed the same word")
    func lastWordWins() throws {
        var dictionary = TermDictionary(entries: [
            odyssey,
            DictionaryEntry(canonical: "敖德薩", aliases: ["奧德薩"], category: "places"),
        ])
        #expect(dictionary.entry(for: "奧德薩")?.canonical == "敖德薩")
        dictionary.merge(
            TermDictionary(entries: [
                DictionaryEntry(
                    canonical: "《奧德賽》", aliases: ["奧德薩"], category: "taught", extends: true)
            ]))
        #expect(dictionary.entry(for: "奧德薩")?.canonical == "《奧德賽》")
        // The place is still a term; it lost one alias and nothing else.
        #expect(dictionary.entry(for: "敖德薩")?.canonical == "敖德薩")
    }

    @Test("the same spelling in two categories extends the one the spelling resolves to")
    func theLaterOfTwo() throws {
        var dictionary = TermDictionary(entries: [
            DictionaryEntry(canonical: "鼠疫", aliases: ["數義"], category: "diseases"),
            DictionaryEntry(canonical: "鼠疫", aliases: ["數意"], category: "books"),
        ])
        dictionary.merge(
            TermDictionary(entries: [
                DictionaryEntry(
                    canonical: "鼠疫", aliases: ["暑疫"], category: "taught", extends: true)
            ]))
        #expect(dictionary.entry(for: "暑疫")?.category == "books")
        #expect(dictionary.entry(for: "數義")?.category == "diseases")
    }

    @Test("it works within one list as well as across a merge")
    func withinOneList() throws {
        let dictionary = TermDictionary(entries: [
            odyssey,
            DictionaryEntry(
                canonical: "《奧德賽》", aliases: ["奧德薩"], category: "taught", extends: true),
        ])
        #expect(dictionary.entries.count == 1)
        #expect(dictionary.entry(for: "奧德薩")?.category == "books")
    }

    @Test("an alias the term already has is not listed twice")
    func noDuplicates() throws {
        var dictionary = TermDictionary(entries: [odyssey])
        dictionary.merge(
            TermDictionary(entries: [
                DictionaryEntry(
                    canonical: "《奧德賽》", aliases: ["奧德賽"], category: "taught", extends: true)
            ]))
        #expect(dictionary.entries.first?.aliases == ["奧德賽"])
    }

    @Test("a file says it with extends: true")
    func readFromAFile() throws {
        let yaml = """
            taught:
              - canonical: "《奧德賽》"
                aliases: ["奧德薩"]
                extends: true
              - canonical: "伊利亞德"
                aliases: ["伊里亞德"]
            """
        let loaded = try DictionaryLoader.load(yaml: yaml, from: URL(fileURLWithPath: "/t.yaml"))
        #expect(loaded.entries.map(\.extends) == [true, false])
    }
}

@Suite("What may be taught")
struct LessonTests {

    private let dictionary = TermDictionary(entries: [
        DictionaryEntry(canonical: "《奧德賽》", aliases: ["奧德賽", "奧德塞"], category: "books"),
        DictionaryEntry(canonical: "卡繆", aliases: ["卡謬"], category: "people"),
        DictionaryEntry(canonical: "WhisperKit", aliases: ["Whisper Kit"], category: "ai"),
    ])

    @Test("a word nobody declared is taught as it was typed, less the spaces around it")
    func plain() throws {
        let lesson = try teach("  伊里亞德 ", "伊利亞德\n", knowing: dictionary)
        #expect(lesson == TaughtTerms.Lesson(heard: "伊里亞德", meant: "伊利亞德"))
    }

    @Test("a word the dictionary already writes its own way takes that spelling")
    func takesTheDictionarysSpelling() throws {
        // Typed bare, and as an alias: both are the term the dictionary writes 《奧德賽》.
        #expect(try teach("奧德薩", "奧德賽", knowing: dictionary).meant == "《奧德賽》")
        #expect(try teach("奧德薩", "奧德塞", knowing: dictionary).meant == "《奧德賽》")
        #expect(try teach("威斯伯", "whisperkit", knowing: dictionary).meant == "WhisperKit")
    }

    @Test(
        "what cannot be taught is refused with the reason",
        arguments: [
            ("", "卡繆", TaughtTerms.Refusal.nothingHeard),
            ("  ", "卡繆", .nothingHeard),
            ("卡謬", " ", .nothingMeant),
            ("伊利亞德", "伊利亞德", .same),
            ("在", "再", .tooShort),
            // The dictionary does this already.
            ("卡謬", "卡繆", .alreadyKnown("卡繆")),
            ("奧德塞", "奧德賽", .alreadyKnown("《奧德賽》")),
            ("whisperkit", "WhisperKit", .alreadyKnown("WhisperKit")),
            ("whisper kit", "whisperkit", .alreadyKnown("WhisperKit")),
            // How a term is written is not a mistake to be corrected from here.
            ("卡繆", "加繆", .isATerm("卡繆")),
            ("《奧德賽》", "奧德賽記", .isATerm("《奧德賽》")),
            ("whisperkit", "Whisper", .isATerm("WhisperKit")),
        ])
    func refused(heard: String, meant: String, why: TaughtTerms.Refusal) {
        #expect(
            TaughtTerms.lesson(heard: heard, meant: meant, knowing: dictionary) == .failure(why))
    }

    @Test("capitals alone can be taught, and make a term with nothing to add to it")
    func capitalsOnly() throws {
        let lesson = try teach("iphone", "iPhone", knowing: dictionary)
        #expect(lesson.entry.canonical == "iPhone")
        #expect(lesson.entry.aliases.isEmpty)
        let resolver = DictionaryResolver(dictionary: TermDictionary(entries: [lesson.entry]))
        let written = try resolver.resolve("我的iphone壞了").rendered
        #expect(written == "我的iPhone壞了")
    }

    @Test("an alias of one term may be taught as another: the later lesson is the person's")
    func overruling() throws {
        let lesson = try teach("奧德塞", "敖德薩", knowing: dictionary)
        #expect(lesson == TaughtTerms.Lesson(heard: "奧德塞", meant: "敖德薩"))
    }
}

@Suite("Keeping what was taught")
struct TaughtTermsTests {

    @Test("two words for one term are one entry, in the order they were taught")
    func accumulates() throws {
        var entries = TaughtTerms.adding(try teach("伊里亞德", "伊利亞德"), to: [])
        entries = TaughtTerms.adding(try teach("一利亞德", "伊利亞德"), to: entries)
        #expect(entries.count == 1)
        #expect(entries.first?.aliases == ["伊里亞德", "一利亞德"])
        #expect(entries.map(\.extends) == [true])
    }

    @Test("a word taught twice is the later lesson, and the earlier one is forgotten")
    func taughtTwice() throws {
        var entries = TaughtTerms.adding(try teach("奧德薩", "敖德薩"), to: [])
        entries = TaughtTerms.adding(try teach("伊里亞德", "伊利亞德"), to: entries)
        entries = TaughtTerms.adding(try teach("奧德薩", "《奧德賽》"), to: entries)
        #expect(entries.map(\.canonical) == ["伊利亞德", "《奧德賽》"])
        #expect(entries.last?.aliases == ["奧德薩"])
    }

    @Test("teaching the same thing again changes nothing")
    func sameLessonTwice() throws {
        let once = TaughtTerms.adding(try teach("伊里亞德", "伊利亞德"), to: [])
        #expect(TaughtTerms.adding(try teach("伊里亞德", "伊利亞德"), to: once) == once)
    }

    @Test("a term taught for its capitals stays when another word is taught")
    func capitalsStay() throws {
        var entries = TaughtTerms.adding(try teach("iphone", "iPhone"), to: [])
        entries = TaughtTerms.adding(try teach("伊里亞德", "伊利亞德"), to: entries)
        #expect(entries.map(\.canonical) == ["iPhone", "伊利亞德"])
        entries = TaughtTerms.adding(try teach("愛鳳", "iPhone"), to: entries)
        #expect(entries.first?.aliases == ["愛鳳"])
    }

    @Test("what is written is read back as the same entries")
    func roundTrip() throws {
        var entries: [DictionaryEntry] = []
        for (heard, meant) in [
            ("伊里亞德", "伊利亞德"), ("say \"hi\"", "Say \\ Hi"), ("iphone", "iPhone"),
            ("一利亞德", "伊利亞德"), ("C井", "C#"), ("冒號: 的", "冒號：的"),
        ] {
            entries = TaughtTerms.adding(try teach(heard, meant), to: entries)
        }
        let text = TaughtTerms.render(entries)
        let loaded = try DictionaryLoader.load(yaml: text, from: URL(fileURLWithPath: "/t.yaml"))
        #expect(loaded.entries == entries)
    }

    @Test("nothing taught is still a file that loads")
    func emptyFile() throws {
        let text = TaughtTerms.render([])
        let loaded = try DictionaryLoader.load(yaml: text, from: URL(fileURLWithPath: "/t.yaml"))
        #expect(loaded.entries.isEmpty)
    }

    @Test("the folder is made if it is not there, and both are the owner's alone")
    func madePrivate() throws {
        let folder = try DictionaryFolder()
        let inner = folder.url.appendingPathComponent("dictionary", isDirectory: true)
        try TaughtTerms.add(try teach("伊里亞德", "伊利亞德"), in: inner)
        let manager = FileManager.default
        let file = try manager.attributesOfItem(atPath: TaughtTerms.file(in: inner).path)
        #expect((file[.posixPermissions] as? NSNumber)?.intValue == 0o600)
        let directory = try manager.attributesOfItem(atPath: inner.path)
        #expect((directory[.posixPermissions] as? NSNumber)?.intValue == 0o700)
    }

    @Test("a file that cannot be read is left exactly as it is")
    func unreadableIsNotOverwritten() throws {
        let broken = "taught:\n  - canonical: [not, a, word\n"
        let folder = try DictionaryFolder([TaughtTerms.fileName: broken])
        #expect(throws: TaughtTerms.WriteError.self) {
            try TaughtTerms.add(try teach("伊里亞德", "伊利亞德"), in: folder.url)
        }
        #expect(try folder.taughtFile == broken)
    }

    @Test("a person's own file is never rewritten, only the app's")
    func handKeptFileIsUntouched() throws {
        let mine = """
            # 我自己的詞，這行註解要留著
            people:
              - canonical: "加繆"
                aliases: ["卡謬"]
            """
        let folder = try DictionaryFolder(["my-terms.yaml": mine])
        try TaughtTerms.add(try teach("嘉繆", "加繆"), in: folder.url)
        let kept = try String(
            contentsOf: folder.url.appendingPathComponent("my-terms.yaml"), encoding: .utf8)
        #expect(kept == mine)
    }
}

@Suite("What was taught, in the next sentence")
struct TaughtInThePipelineTests {

    @Test("a new alias for a shipped title is a title, and rules still see it as one")
    func extendsAShippedTerm() throws {
        let folder = try DictionaryFolder()
        let before = try folder.pipeline()
        #expect(try before.run("我讀歐迪西跟鼠疫").rendered == "我讀歐迪西跟《鼠疫》")

        let lesson = try teach("歐迪西", "奧德賽", knowing: before.resolver.dictionary)
        #expect(lesson.meant == "《奧德賽》")
        try TaughtTerms.add(lesson, in: folder.url)

        // 跟 becomes 和 only between two book titles: the taught alias is in `books`,
        // because the term it was added to is.
        let after = try folder.pipeline()
        let result = try after.run("我讀歐迪西跟鼠疫")
        #expect(result.rendered == "我讀《奧德賽》和《鼠疫》")
        #expect(try after.run(result.rendered).rendered == result.rendered)
        // What the shipped entry had is all still there.
        #expect(try after.run("奧德塞").rendered == "《奧德賽》")
        #expect(after.resolver.dictionary.entry(for: "歐迪西")?.match == .phonetic)
    }

    @Test("the try-out says what the kept lesson then does")
    func previewMatchesTheRealThing() throws {
        let folder = try DictionaryFolder()
        let before = try folder.pipeline()
        let lesson = try teach("歐迪西", "奧德賽", knowing: before.resolver.dictionary)
        let tried = try before.taught(lesson).run("我讀歐迪西跟鼠疫").rendered
        try TaughtTerms.add(lesson, in: folder.url)
        #expect(try folder.pipeline().run("我讀歐迪西跟鼠疫").rendered == tried)
        // Trying a lesson teaches nothing.
        #expect(try before.run("我讀歐迪西跟鼠疫").rendered == "我讀歐迪西跟《鼠疫》")
    }

    @Test("it is read after a person's other files, whatever they are called")
    func readLast() throws {
        let folder = try DictionaryFolder([
            "my-terms.yaml": """
            places:
              - canonical: "敖德薩"
                aliases: ["奧德薩"]
            """,
            // Sorts after the app's own file, and is still read before it.
            "zebra.yaml": """
            places:
              - canonical: "奧德河"
                aliases: ["奧得河", "奧德薩"]
            """,
            "projects/novel.yaml": """
            places:
              - canonical: "奧德城"
                aliases: ["奧德薩"]
            """,
        ])
        #expect(try folder.pipeline().run("去奧德薩").rendered == "去奧德城")
        let dictionary = try folder.pipeline().resolver.dictionary
        try TaughtTerms.add(try teach("奧德薩", "奧德賽", knowing: dictionary), in: folder.url)
        #expect(try folder.pipeline().run("去奧德薩").rendered == "去《奧德賽》")
        #expect(try folder.pipeline().run("去敖德薩和奧得河").rendered == "去敖德薩和奧德河")
    }

    @Test("a term in the person's own file gains the alias and keeps its conditions")
    func extendsAPersonalTerm() throws {
        let folder = try DictionaryFolder([
            "my-terms.yaml": """
            tools:
              - canonical: "三號機"
                aliases: ["三號雞"]
                notPrecededBy: ["第"]
            """
        ])
        let dictionary = try folder.pipeline().resolver.dictionary
        try TaughtTerms.add(try teach("山號機", "三號雞", knowing: dictionary), in: folder.url)
        let pipeline = try folder.pipeline()
        #expect(try pipeline.run("山號機很快").rendered == "三號機很快")
        #expect(try pipeline.run("第山號機很快").rendered == "第山號機很快")
        #expect(try folder.taughtFile.contains("canonical: \"三號機\""))
    }

    @Test("a Simplified sentence meets a word taught in Traditional")
    func taughtInTraditionalHeardInSimplified() throws {
        let folder = try DictionaryFolder()
        try TaughtTerms.add(try teach("伊里亞德", "伊利亞德"), in: folder.url)
        #expect(try folder.pipeline().run("我读伊里亚德的时候").rendered == "我讀伊利亞德的時候")
    }
}

@Suite("Taking a lesson back")
struct TakingBackTests {

    private func taught(_ lessons: [(String, String)]) throws -> [DictionaryEntry] {
        var entries: [DictionaryEntry] = []
        for (heard, meant) in lessons {
            entries = TaughtTerms.adding(try teach(heard, meant), to: entries)
        }
        return entries
    }

    private typealias Kept = TaughtTerms.Kept

    @Test("what is kept is listed a word to a line, in the order of the file")
    func listed() throws {
        let entries = try taught([
            ("伊里亞德", "伊利亞德"), ("iphone", "iPhone"), ("奧德薩", "敖德薩"),
            ("一利亞德", "伊利亞德"),
        ])
        #expect(
            TaughtTerms.kept(in: entries) == [
                Kept(heard: "伊里亞德", meant: "伊利亞德"),
                Kept(heard: "一利亞德", meant: "伊利亞德"),
                Kept(heard: nil, meant: "iPhone"),
                Kept(heard: "奧德薩", meant: "敖德薩"),
            ])
        #expect(TaughtTerms.kept(in: []).isEmpty)
    }

    @Test("only the word asked for goes: the term keeps its other word")
    func oneOfTwo() throws {
        let entries = try taught([("伊里亞德", "伊利亞德"), ("一利亞德", "伊利亞德")])
        let left = TaughtTerms.removing(Kept(heard: "伊里亞德", meant: "伊利亞德"), from: entries)
        #expect(left.map(\.canonical) == ["伊利亞德"])
        #expect(left.first?.aliases == ["一利亞德"])
        #expect(left.first?.extends == true)
    }

    @Test("a term left with no word is dropped, and the others stay as they were")
    func lastWord() throws {
        let entries = try taught([
            ("伊里亞德", "伊利亞德"), ("奧德薩", "敖德薩"), ("愛鳳", "iPhone"),
        ])
        let left = TaughtTerms.removing(Kept(heard: "奧德薩", meant: "敖德薩"), from: entries)
        #expect(left == [entries[0], entries[2]])
    }

    @Test("a term kept for its spelling alone is taken out by that line")
    func spellingAlone() throws {
        let entries = try taught([("iphone", "iPhone"), ("伊里亞德", "伊利亞德")])
        let left = TaughtTerms.removing(Kept(heard: nil, meant: "iPhone"), from: entries)
        #expect(left.map(\.canonical) == ["伊利亞德"])
        // A term with a word of its own is not a spelling lesson, and that line does
        // not take it out.
        let same = TaughtTerms.removing(Kept(heard: nil, meant: "伊利亞德"), from: entries)
        #expect(same == entries)
    }

    @Test(
        "what is not there takes nothing out",
        arguments: [
            Kept(heard: "伊里亞得", meant: "伊利亞德"),
            Kept(heard: "伊里亞德", meant: "伊利亞得"),
            Kept(heard: "奧德薩", meant: "伊利亞德"),
            Kept(heard: "IPHONE", meant: "iPhone"),
        ])
    func notThere(lesson: TaughtTerms.Kept) throws {
        let entries = try taught([
            ("伊里亞德", "伊利亞德"), ("奧德薩", "敖德薩"), ("愛鳳", "iPhone"),
        ])
        #expect(TaughtTerms.removing(lesson, from: entries) == entries)
    }

    @Test("in the file, every other lesson's lines are as they were, byte for byte")
    func restOfTheFile() throws {
        let folder = try DictionaryFolder()
        for (heard, meant) in [
            ("伊里亞德", "伊利亞德"), ("奧德薩", "敖德薩"), ("say \"hi\"", "Say \\ Hi"),
            ("一利亞德", "伊利亞德"),
        ] {
            try TaughtTerms.add(try teach(heard, meant), in: folder.url)
        }
        let before = try folder.taughtFile
        #expect(try TaughtTerms.remove(Kept(heard: "奧德薩", meant: "敖德薩"), in: folder.url))
        let after = try folder.taughtFile

        // The term's three lines are gone and nothing else has changed.
        var lines = before.components(separatedBy: "\n")
        let start = try #require(lines.firstIndex(of: "  - canonical: \"敖德薩\""))
        lines.removeSubrange(start..<start + 3)
        #expect(after == lines.joined(separator: "\n"))

        // One word of two: one line differs, and only by that word.
        #expect(try TaughtTerms.remove(Kept(heard: "伊里亞德", meant: "伊利亞德"), in: folder.url))
        let last = try folder.taughtFile
        let changed = zip(after.components(separatedBy: "\n"), last.components(separatedBy: "\n"))
            .filter { $0 != $1 }
        #expect(changed.count == 1)
        #expect(changed.first?.0 == "    aliases: [\"伊里亞德\", \"一利亞德\"]")
        #expect(changed.first?.1 == "    aliases: [\"一利亞德\"]")
    }

    @Test("the file stays the owner's alone, and the last lesson out leaves a file that loads")
    func emptied() throws {
        let folder = try DictionaryFolder()
        try TaughtTerms.add(try teach("伊里亞德", "伊利亞德"), in: folder.url)
        #expect(try TaughtTerms.remove(Kept(heard: "伊里亞德", meant: "伊利亞德"), in: folder.url))
        #expect(try TaughtTerms.entries(in: folder.url).isEmpty)
        let file = try FileManager.default.attributesOfItem(
            atPath: TaughtTerms.file(in: folder.url).path)
        #expect((file[.posixPermissions] as? NSNumber)?.intValue == 0o600)
        #expect(try folder.pipeline().problems.isEmpty)
    }

    @Test("a lesson that is not there writes nothing")
    func nothingWritten() throws {
        let folder = try DictionaryFolder()
        try TaughtTerms.add(try teach("伊里亞德", "伊利亞德"), in: folder.url)
        let file = TaughtTerms.file(in: folder.url)
        let text = try folder.taughtFile
        let date = try FileManager.default.attributesOfItem(atPath: file.path)[.modificationDate]
        #expect(try !TaughtTerms.remove(Kept(heard: "奧德薩", meant: "敖德薩"), in: folder.url))
        #expect(try folder.taughtFile == text)
        #expect(
            try FileManager.default.attributesOfItem(atPath: file.path)[.modificationDate]
                as? Date == date as? Date)
    }

    @Test("with no taught file there is nothing to take out, and none is made")
    func noFile() throws {
        let folder = try DictionaryFolder()
        let inner = folder.url.appendingPathComponent("dictionary", isDirectory: true)
        #expect(try !TaughtTerms.remove(Kept(heard: "伊里亞德", meant: "伊利亞德"), in: inner))
        #expect(!FileManager.default.fileExists(atPath: inner.path))
        #expect(try !TaughtTerms.remove(Kept(heard: "伊里亞德", meant: "伊利亞德"), in: folder.url))
        #expect(!FileManager.default.fileExists(atPath: TaughtTerms.file(in: folder.url).path))
    }

    @Test("a file that cannot be read is left exactly as it is")
    func unreadableIsNotOverwritten() throws {
        let broken = "taught:\n  - canonical: [not, a, word\n"
        let folder = try DictionaryFolder([TaughtTerms.fileName: broken])
        #expect(throws: TaughtTerms.WriteError.self) {
            try TaughtTerms.remove(Kept(heard: "伊里亞德", meant: "伊利亞德"), in: folder.url)
        }
        #expect(try folder.taughtFile == broken)
    }

    @Test("a person's own file is never touched, though it says the same thing")
    func handKeptFileIsUntouched() throws {
        let mine = """
            # 我自己的詞，這行註解要留著
            people:
              - canonical: "加繆"
                aliases: ["卡謬", "嘉繆"]
            """
        let project = """
            taught:
              - canonical: "加繆"
                aliases: ["嘉繆"]
                extends: true
            """
        let folder = try DictionaryFolder([
            "my-terms.yaml": mine, "projects/carried.yaml": project,
        ])
        try TaughtTerms.add(try teach("佳繆", "加繆"), in: folder.url)
        try TaughtTerms.add(try teach("嘉繆", "加繆"), in: folder.url)
        let files = ["my-terms.yaml", "projects/carried.yaml"].map {
            folder.url.appendingPathComponent($0)
        }
        let dates = try files.map {
            try FileManager.default.attributesOfItem(atPath: $0.path)[.modificationDate] as? Date
        }

        #expect(try TaughtTerms.remove(Kept(heard: "嘉繆", meant: "加繆"), in: folder.url))

        #expect(try String(contentsOf: files[0], encoding: .utf8) == mine)
        #expect(try String(contentsOf: files[1], encoding: .utf8) == project)
        let after = try files.map {
            try FileManager.default.attributesOfItem(atPath: $0.path)[.modificationDate] as? Date
        }
        #expect(after == dates)
        #expect(try TaughtTerms.entries(in: folder.url).map(\.aliases) == [["佳繆"]])
        // What the person's own files say about the word is still what happens.
        #expect(try folder.pipeline().run("嘉繆寫的").rendered == "加繆寫的")
    }

    @Test("the next sentence no longer changes that word, and still changes the other")
    func inTheNextSentence() throws {
        let folder = try DictionaryFolder()
        try TaughtTerms.add(try teach("伊里亞德", "伊利亞德"), in: folder.url)
        try TaughtTerms.add(try teach("奧德薩", "敖德薩"), in: folder.url)
        #expect(try folder.pipeline().run("伊里亞德和奧德薩").rendered == "伊利亞德和敖德薩")
        try TaughtTerms.remove(Kept(heard: "伊里亞德", meant: "伊利亞德"), in: folder.url)
        #expect(try folder.pipeline().run("伊里亞德和奧德薩").rendered == "伊里亞德和敖德薩")
    }
}

@Suite("Trying a lesson on a sentence")
struct TrialTests {

    @Test("it says how the sentence would then be written, and takes the dictionary's spelling")
    func ready() throws {
        let pipeline = try DictionaryFolder().pipeline()
        let trial = pipeline.trial(heard: "歐迪西", meant: "奧德賽", on: "我讀歐迪西跟鼠疫")
        guard case .ready(let lesson, let sentence) = trial else {
            Issue.record("not ready: \(trial)")
            return
        }
        #expect(lesson.heard == "歐迪西")
        #expect(lesson.meant == "《奧德賽》")
        #expect(sentence == "我讀《奧德賽》和《鼠疫》")
    }

    @Test("a sentence without the word would not change, and the lesson can still be kept")
    func notInThisSentence() throws {
        let pipeline = try DictionaryFolder().pipeline()
        let trial = pipeline.trial(heard: "歐迪西", meant: "奧德賽", on: "我讀鼠疫")
        #expect(trial == .ready(try teach("歐迪西", "《奧德賽》"), sentence: nil))
    }

    @Test("what may not be taught is refused with its reason")
    func refused() throws {
        let pipeline = try DictionaryFolder().pipeline()
        #expect(pipeline.trial(heard: "德", meant: "得", on: "奧德賽") == .refused(.tooShort))
        #expect(
            pipeline.trial(heard: "奧德塞", meant: "奧德賽", on: "奧德塞")
                == .refused(.alreadyKnown("《奧德賽》")))
        #expect(pipeline.trial(heard: " ", meant: "奧德賽", on: "奧德賽") == .refused(.nothingHeard))
    }

    @Test("trying teaches nothing, and says what keeping then does")
    func matchesTheRealThing() throws {
        let folder = try DictionaryFolder()
        let before = try folder.pipeline()
        let trial = before.trial(heard: "歐迪西", meant: "奧德賽", on: "我讀歐迪西跟鼠疫")
        guard case .ready(let lesson, let sentence) = trial else {
            Issue.record("not ready: \(trial)")
            return
        }
        #expect(try before.run("我讀歐迪西跟鼠疫").rendered == "我讀歐迪西跟《鼠疫》")
        #expect(!FileManager.default.fileExists(atPath: TaughtTerms.file(in: folder.url).path))
        try TaughtTerms.add(lesson, in: folder.url)
        #expect(try folder.pipeline().run("我讀歐迪西跟鼠疫").rendered == sentence)
    }
}

/// One machine's lessons carried to another, which teaches words of its own.
///
/// The taught file of the machine they came from goes into `projects/` under a name
/// that sorts last there, and the taught file of the machine they are carried to holds
/// only what that machine was taught. Then carrying them again never writes over what
/// was taught here.
@Suite("Lessons carried from another machine")
struct CarriedLessonsTests {

    private static let terms = """
        books:
          - canonical: "《伊利亞德》"
            aliases: ["伊利亞德"]
            notFollowedBy: ["號"]
        """
    private static let zebra = """
        places:
          - canonical: "敖德薩"
            aliases: ["奧德薩"]
        """
    private static let novel = """
        people:
          - canonical: "加繆"
            aliases: ["卡謬"]
        places:
          - canonical: "奧德城"
            aliases: ["奧德薩"]
        """
    /// What the first machine was taught: a word for a term of a top file, one for a
    /// term of a project's, one for a term nobody declared, and a word a project had
    /// claimed, taught as something else.
    private static let lessons = """
        taught:
          - canonical: "《伊利亞德》"
            aliases: ["伊里亞德"]
            extends: true
          - canonical: "加繆"
            aliases: ["嘉繆"]
            extends: true
          - canonical: "三號機"
            aliases: ["山號機"]
            extends: true
          - canonical: "敖德薩"
            aliases: ["奧德薩"]
            extends: true
        """

    /// As the files are on the machine the lessons were taught on.
    private func asTaught() throws -> DictionaryFolder {
        try DictionaryFolder([
            "my-terms.yaml": Self.terms, "zebra.yaml": Self.zebra,
            "projects/novel.yaml": Self.novel, TaughtTerms.fileName: Self.lessons,
        ])
    }

    /// As they are carried: the same files, and the lessons last among the projects.
    private func carried() throws -> DictionaryFolder {
        try DictionaryFolder([
            "my-terms.yaml": Self.terms, "zebra.yaml": Self.zebra,
            "projects/novel.yaml": Self.novel, "projects/zz-taught-elsewhere.yaml": Self.lessons,
        ])
    }

    @Test("a term of a top file is extended from a project file, and again from the taught file")
    func extendedTwice() throws {
        let folder = try carried()
        try TaughtTerms.add(try teach("一利亞德", "《伊利亞德》"), in: folder.url)
        let dictionary = DictionaryLoader.loadPersonal(in: folder.url).dictionary
        let term = try #require(dictionary.entry(for: "一利亞德"))
        #expect(term.canonical == "《伊利亞德》")
        #expect(term.aliases == ["伊利亞德", "伊里亞德", "一利亞德"])
        // Still the term its own file declared.
        #expect(term.category == "books")
        #expect(term.notFollowedBy == ["號"])
        #expect(!term.extends)
    }

    @Test("carried that way, the files give the dictionary they gave where they were taught")
    func sameDictionary() throws {
        // Held by name: a folder is gone when nothing holds it.
        let taught = try asTaught()
        let carried = try carried()
        let there = DictionaryLoader.loadPersonal(in: taught.url)
        let here = DictionaryLoader.loadPersonal(in: carried.url)
        #expect(there.problems.isEmpty)
        #expect(here.problems.isEmpty)
        #expect(here.dictionary.entries == there.dictionary.entries)
        // Four terms declared and one that only a lesson names. Without this, two
        // folders that were both read as empty would pass.
        #expect(here.dictionary.entries.count == 5)

        let sentence = "伊里亞德和嘉繆去奧德薩看山號機"
        let written = try taught.pipeline().run(sentence).rendered
        #expect(written == "《伊利亞德》和加繆去敖德薩看三號機")
        #expect(try carried.pipeline().run(sentence).rendered == written)
    }

    @Test("a lesson carried under a name that sorts too early is not the same dictionary")
    func theNameMatters() throws {
        // Before the project file that claims the same word: the project wins, where
        // on the machine it was taught on the lesson did.
        let early = try DictionaryFolder([
            "my-terms.yaml": Self.terms, "zebra.yaml": Self.zebra,
            "projects/novel.yaml": Self.novel, "projects/a-taught-elsewhere.yaml": Self.lessons,
        ])
        #expect(try asTaught().pipeline().run("去奧德薩").rendered == "去敖德薩")
        #expect(try early.pipeline().run("去奧德薩").rendered == "去奧德城")
    }

    @Test("what is taught here has the last word, and taking it back gives the carried lesson")
    func taughtHere() throws {
        let folder = try carried()
        let carriedFile = folder.url.appendingPathComponent("projects/zz-taught-elsewhere.yaml")
        #expect(try folder.pipeline().run("去奧德薩").rendered == "去敖德薩")

        let dictionary = try folder.pipeline().resolver.dictionary
        let lesson = try teach("奧德薩", "奧德賽", knowing: dictionary)
        try TaughtTerms.add(lesson, in: folder.url)
        #expect(try folder.pipeline().run("去奧德薩").rendered == "去《奧德賽》")
        // The list of what was taught here has that lesson and none of the carried ones.
        #expect(
            TaughtTerms.kept(in: try TaughtTerms.entries(in: folder.url))
                == [TaughtTerms.Kept(heard: "奧德薩", meant: "《奧德賽》")])

        try TaughtTerms.remove(
            TaughtTerms.Kept(heard: "奧德薩", meant: "《奧德賽》"), in: folder.url)
        #expect(try folder.pipeline().run("去奧德薩").rendered == "去敖德薩")
        #expect(try String(contentsOf: carriedFile, encoding: .utf8) == Self.lessons)
    }
}
