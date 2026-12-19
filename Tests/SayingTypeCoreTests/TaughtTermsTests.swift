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
