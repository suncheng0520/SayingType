import Foundation
import Testing

@testable import SayingTypeCore

private let ruleDirectory = repositoryRoot.appendingPathComponent("rules")

@Suite("Importing vocabulary collected elsewhere")
struct VocabularyImporterTests {

    private let terms = """
        # A heading, then plain terms.
        people:
          - 林書豪   # a note the importer must not need
          - 阿明
        tools:
          - Claude Code
          - 2077
        """

    private let corrections = """
        simple_replacements:
          - { from: "林書好", to: "林書豪" }
          - { from: "林書號", to: "林書豪" }
          - { from: "cloud code", to: "Claude Code" }
          - { from: "鼻豆炎", to: "鼻竇炎" }
          - { from: "比豆炎", to: "鼻竇炎" }
        context_replacements:
          - { pattern: "城市(幫|寫)", replace: "程式\\\\1", note: "only in a technical context" }
        """

    private func outcome() throws -> VocabularyImporter.Outcome {
        VocabularyImporter.convert(
            terms: try VocabularyImporter.parseTerms(yaml: terms),
            corrections: try VocabularyImporter.parseCorrections(yaml: corrections).corrections
        )
    }

    @Test("every listed term becomes a canonical form under its heading")
    func termsBecomeEntries() throws {
        let entries = try outcome().entries
        #expect(entries.first { $0.canonical == "阿明" }?.category == "people")
        #expect(entries.first { $0.canonical == "Claude Code" }?.category == "tools")
    }

    @Test("a bare number is a term, not something to drop")
    func numbersAreTerms() throws {
        #expect(try outcome().entries.contains { $0.canonical == "2077" })
    }

    @Test("a correction to a listed term becomes an alias of that term")
    func correctionsBecomeAliases() throws {
        let entry = try #require(try outcome().entries.first { $0.canonical == "林書豪" })
        #expect(entry.aliases == ["林書好", "林書號"])
        #expect(entry.match == .exact)
    }

    @Test("a correction to an ordinary word gets an entry of its own")
    func ordinaryWordsGetEntries() throws {
        let entry = try #require(try outcome().entries.first { $0.canonical == "鼻竇炎" })
        #expect(entry.category == VocabularyImporter.correctionsCategory)
        #expect(entry.aliases == ["鼻豆炎", "比豆炎"])
    }

    @Test("context-bound rules are counted, not converted")
    func contextRulesAreCounted() throws {
        let parsed = try VocabularyImporter.parseCorrections(yaml: corrections)
        #expect(parsed.contextRuleCount == 1)
        #expect(parsed.corrections.count == 5)
    }

    @Test("what cannot be carried over is reported with the reason")
    func unsafeCorrectionsAreSkipped() {
        let result = VocabularyImporter.convert(
            terms: [(category: "people", terms: ["阿明", "阿名"])],
            corrections: [
                .init(from: "被", to: "背"),  // one character, replaced everywhere
                .init(from: "阿名", to: "阿明"),  // the "error" is also listed as correct
                .init(from: "阿民", to: "阿明"),
                .init(from: "阿民", to: "阿敏"),  // the same error, two answers
                .init(from: "阿明", to: "阿明"),
            ]
        )
        #expect(result.entries.first { $0.canonical == "阿明" }?.aliases == ["阿民"])
        #expect(!result.entries.contains { $0.canonical == "背" })
        #expect(!result.entries.contains { $0.canonical == "阿敏" })
        #expect(result.skipped.count == 4)
    }

    @Test("the written file loads back as the same entries")
    func renderRoundTrips() throws {
        let entries = try outcome().entries
        let yaml = VocabularyImporter.render(entries, header: ["Generated.", "", "Do not edit."])
        let loaded = try DictionaryLoader.load(yaml: yaml, from: URL(fileURLWithPath: "x.yaml"))
        #expect(loaded.entries == entries)
    }

    @Test("quotes and backslashes in a term survive the file")
    func renderEscapes() throws {
        let entries = [
            DictionaryEntry(canonical: #"C:\"Program""#, aliases: ["yes", "null"], category: "t")
        ]
        let yaml = VocabularyImporter.render(entries)
        let loaded = try DictionaryLoader.load(yaml: yaml, from: URL(fileURLWithPath: "x.yaml"))
        #expect(loaded.entries == entries)
    }

    @Test("an imported alias corrects text, and the result is stable")
    func importedAliasesResolve() throws {
        let resolver = DictionaryResolver(
            dictionary: TermDictionary(entries: try outcome().entries))
        let once = try resolver.resolve(AnnotatedText(raw: "林書好用cloud code之後鼻豆炎了"))
        #expect(once.rendered == "林書豪用Claude Code之後鼻竇炎了")
        #expect(try resolver.resolve(once).rendered == once.rendered)
    }
}

@Suite("Dictionary terms and script conversion")
struct DictionaryScriptConversionTests {

    private func pipeline(_ entries: [DictionaryEntry]) throws -> Pipeline {
        Pipeline(
            mode: .correct,
            resolver: DictionaryResolver(dictionary: TermDictionary(entries: entries)),
            ruleEngine: RuleEngine(
                ruleSet: try RuleLoader.load(profile: "writing", in: ruleDirectory))
        )
    }

    @Test("the conversion really does rewrite these, or the tests below prove nothing")
    func conversionRewritesTraditionalCharacters() {
        let normalizer = ScriptNormalizer()
        #expect(normalizer.convert("沉香木") == "沈香木")
        #expect(normalizer.convert("寒舍花") == "寒捨花")
    }

    @Test("a canonical term survives conversion, on the first pass and the second")
    func canonicalSurvives() throws {
        let pipeline = try pipeline([
            DictionaryEntry(canonical: "沉香木", aliases: ["陳香木"], category: "books")
        ])
        let once = try pipeline.run("我在讀陳香木").rendered
        #expect(once == "我在讀沉香木")
        #expect(try pipeline.run(once).rendered == once)
        // Said correctly in the first place, it is damaged by conversion and then restored.
        #expect(try pipeline.run("我在讀沉香木").rendered == "我在讀沉香木")
    }

    @Test("an alias is found in the form conversion leaves it in")
    func aliasSurvives() throws {
        let pipeline = try pipeline([
            DictionaryEntry(canonical: "含笑花", aliases: ["寒舍花"], category: "concepts")
        ])
        #expect(try pipeline.run("想到寒舍花這件事").rendered == "想到含笑花這件事")
    }

    @Test("a form somebody wrote outranks one derived by conversion")
    func writtenFormWins() {
        // 沈香木 is what conversion makes of the first entry's canonical form, and it is
        // also a term in its own right. The entry that says so must be the one found.
        let dictionary = TermDictionary(entries: [
            DictionaryEntry(canonical: "沉香木", category: "books"),
            DictionaryEntry(canonical: "沈香木", category: "other"),
        ])
        #expect(dictionary.entry(for: "沈香木")?.category == "other")
        #expect(dictionary.entry(for: "沉香木")?.category == "books")
    }
}

@Suite("A person's own dictionary")
struct UserDictionaryTests {

    private func temporaryDirectory() throws -> URL {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("sayingtype-tests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    private func pipeline(user: URL?) throws -> Pipeline {
        try Pipeline.load(
            mode: .correct,
            profile: "writing",
            dictionaries: ["people"],
            dictionaryDirectory: dictionaryDirectory,
            ruleDirectory: ruleDirectory,
            userDictionaryDirectory: user
        )
    }

    @Test("it is loaded last, so its spelling wins over the shipped one")
    func userEntryWins() throws {
        let directory = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        // The shipped people.yaml writes 卡繆. This person writes 加繆, and says so.
        try """
        people:
          - canonical: "加繆"
            aliases: ["卡繆", "卡謬"]
        """.write(
            to: directory.appendingPathComponent("mine.yaml"), atomically: true, encoding: .utf8)

        #expect(try pipeline(user: directory).run("卡繆的書").rendered == "加繆的書")
        #expect(try pipeline(user: directory).run("加繆的書").rendered == "加繆的書")
    }

    @Test("without one, the shipped dictionary is untouched")
    func noUserDirectory() throws {
        #expect(try pipeline(user: nil).run("卡繆的書").rendered == "卡繆的書")
        let missing = URL(fileURLWithPath: "/nonexistent/sayingtype/dictionary")
        #expect(try pipeline(user: missing).run("卡繆的書").rendered == "卡繆的書")
    }

    @Test("a term declared again in the last file outranks the files in between")
    func redeclaredEntryTakesTheLastPlace() throws {
        let directory = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        // The shipped books.yaml writes 《奧德賽》. An imported list has the title bare, and
        // the person's own file, which sorts last, asks for the brackets back. Declaring an
        // entry the shipped dictionary already has used to file it at the shipped entry's
        // position, below the imported one, and the title came out bare.
        try """
        works:
          - canonical: "奧德賽"
        """.write(
            to: directory.appendingPathComponent("imported-notes.yaml"), atomically: true,
            encoding: .utf8)
        try """
        books:
          - canonical: "《奧德賽》"
            aliases: ["奧德賽"]
        """.write(
            to: directory.appendingPathComponent("my-terms.yaml"), atomically: true,
            encoding: .utf8)
        let pipeline = try Pipeline.load(
            mode: .correct,
            profile: "writing",
            dictionaries: ["books"],
            dictionaryDirectory: dictionaryDirectory,
            ruleDirectory: ruleDirectory,
            userDictionaryDirectory: directory
        )
        let once = try pipeline.run("我讀奧德賽").rendered
        #expect(once == "我讀《奧德賽》")
        #expect(try pipeline.run(once).rendered == once)
    }

    @Test("within it, a file that sorts later wins")
    func laterFileWins() throws {
        let directory = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        try """
        people:
          - canonical: "加繆"
        """.write(
            to: directory.appendingPathComponent("imported-old.yaml"), atomically: true,
            encoding: .utf8)
        try """
        people:
          - canonical: "加繆"
            aliases: ["卡繆"]
        """.write(
            to: directory.appendingPathComponent("my-terms.yaml"), atomically: true,
            encoding: .utf8)
        #expect(try pipeline(user: directory).run("卡繆").rendered == "加繆")
    }
}

@Suite("Choosing prompt terms when they do not all fit")
struct ContextSelectionTests {

    @Test("terms on record as misheard are kept ahead of terms that never were")
    func misheardTermsFirst() {
        var entries = (0..<60).map { DictionaryEntry(canonical: "詞\($0)", category: "test") }
        // Listed first, so by precedence alone it would be the first to be dropped.
        entries.insert(
            DictionaryEntry(canonical: "林書豪", aliases: ["林書好", "林書號"], category: "test"),
            at: 0)
        let engine = ContextEngine(dictionary: TermDictionary(entries: entries))
        let vocabulary = engine.makeContext().vocabulary
        #expect(vocabulary.count == engine.termLimit)
        #expect(vocabulary.first == "林書豪")
        // The rest is still filled by precedence.
        #expect(vocabulary.dropFirst().first == "詞59")
    }

    @Test("the more often a term was misheard, the earlier it is kept")
    func mostMisheardFirst() {
        let entries =
            (0..<60).map { DictionaryEntry(canonical: "詞\($0)", category: "test") } + [
                DictionaryEntry(canonical: "甲", aliases: ["假"], category: "test"),
                DictionaryEntry(canonical: "乙", aliases: ["以", "已", "椅"], category: "test"),
            ]
        let vocabulary = ContextEngine(dictionary: TermDictionary(entries: entries))
            .makeContext().vocabulary
        #expect(Array(vocabulary.prefix(2)) == ["乙", "甲"])
    }

    @Test("the way a title is said does not count as a mishearing")
    func spokenFormIsNotAnError() {
        let title = DictionaryEntry(canonical: "《奧德賽》", aliases: ["奧德賽"], category: "books")
        #expect(ContextEngine.timesMisheard(title) == 0)
        let misheard = DictionaryEntry(
            canonical: "《奧德賽》", aliases: ["奧德賽", "奧德塞"], category: "books")
        #expect(ContextEngine.timesMisheard(misheard) == 1)
    }

    @Test("while everything fits, the order is by precedence, exactly as before")
    func unchangedWhenItFits() {
        let entries = [
            DictionaryEntry(canonical: "甲", aliases: ["假", "價", "架"], category: "test"),
            DictionaryEntry(canonical: "乙", category: "test"),
            DictionaryEntry(canonical: "丙", category: "test"),
        ]
        let vocabulary = ContextEngine(dictionary: TermDictionary(entries: entries))
            .makeContext().vocabulary
        #expect(vocabulary == ["丙", "乙", "甲"])
    }
}

@Suite("Character error rate")
struct CharacterErrorRateTests {

    @Test("identical text scores zero")
    func identical() {
        let score = CharacterErrorRate.score(reference: "今天天氣很好", hypothesis: "今天天氣很好")
        #expect(score.edits == 0)
        #expect(score.rate == 0)
    }

    @Test("one wrong character in six is one edit")
    func substitution() {
        let score = CharacterErrorRate.score(reference: "今天天氣很好", hypothesis: "今天天氣很號")
        #expect(score == CharacterErrorRate.Score(edits: 1, referenceLength: 6))
    }

    @Test("a dropped character and an added one each count")
    func insertionAndDeletion() {
        #expect(CharacterErrorRate.score(reference: "今天天氣很好", hypothesis: "今天氣很好").edits == 1)
        #expect(CharacterErrorRate.score(reference: "今天天氣很好", hypothesis: "今天天氣很好啊").edits == 1)
    }

    @Test("punctuation, spacing and case are not errors")
    func formattingIgnored() {
        let score = CharacterErrorRate.score(
            reference: "我用 Claude Code，寫《奧德賽》。",
            hypothesis: "我用claude code寫奧德賽")
        #expect(score.edits == 0)
    }

    @Test("hearing nothing is every character wrong, and inventing text can exceed that")
    func extremes() {
        #expect(CharacterErrorRate.score(reference: "今天", hypothesis: "").rate == 1)
        #expect(CharacterErrorRate.score(reference: "今天", hypothesis: "今天字幕由志願者提供").rate > 1)
        #expect(CharacterErrorRate.score(reference: "", hypothesis: "").rate == 0)
    }

    @Test("a set is scored by its total characters, not by averaging sentences")
    func totals() {
        let short = CharacterErrorRate.Score(edits: 1, referenceLength: 2)
        let long = CharacterErrorRate.Score(edits: 1, referenceLength: 98)
        #expect((short + long).rate == 0.02)
    }
}
