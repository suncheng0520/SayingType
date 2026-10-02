import Foundation
import Testing

@testable import SayingTypeCore

/// The repository root, found from this file's location, so tests can read the real
/// `dictionary/` and `rules/` files. Those are user-facing configuration at the top level,
/// not SwiftPM resources inside a target.
let repositoryRoot: URL = URL(fileURLWithPath: #filePath)
    .deletingLastPathComponent()  // SayingTypeCoreTests
    .deletingLastPathComponent()  // Tests
    .deletingLastPathComponent()  // repository root

let dictionaryDirectory = repositoryRoot.appendingPathComponent("dictionary")

@Suite("Dictionary loading")
struct DictionaryLoadingTests {

    @Test("parses the schema from the project's own example")
    func parsesExample() throws {
        let yaml = """
            books:
              - canonical: "《奧德賽》"
                aliases:
                  - "奧德賽"
                  - "奧德塞"
            people:
              - canonical: "卡繆"
                aliases:
                  - "卡謬"
                match: phonetic
                note: "Albert Camus"
            """
        let loaded = try DictionaryLoader.load(yaml: yaml, from: URL(fileURLWithPath: "test.yaml"))
        #expect(loaded.entries.count == 2)
        let camus = try #require(loaded.entries.first { $0.canonical == "卡繆" })
        #expect(camus.category == "people")
        #expect(camus.match == .phonetic)
        #expect(camus.note == "Albert Camus")
        let odyssey = try #require(loaded.entries.first { $0.canonical == "《奧德賽》" })
        #expect(odyssey.category == "books")
        #expect(odyssey.match == .exact, "match defaults to exact when omitted")
        #expect(odyssey.aliases == ["奧德賽", "奧德塞"])
    }

    @Test("an entry with no canonical form is reported with its position, not as a decoding error")
    func missingCanonicalIsReported() {
        let yaml = """
            books:
              - aliases: ["奧德賽"]
            """
        #expect(throws: DictionaryLoader.LoadError.self) {
            try DictionaryLoader.load(yaml: yaml, from: URL(fileURLWithPath: "books.yaml"))
        }
    }

    @Test("every dictionary file shipped in the repository loads")
    func repositoryDictionariesLoad() throws {
        let loaded = try DictionaryLoader.loadDirectory(dictionaryDirectory)
        #expect(!loaded.isEmpty)
        #expect(
            loaded.categories.isSuperset(of: ["books", "people", "ai", "general", "programming"]))
    }

    @Test("later files win on conflict")
    func precedence() throws {
        let base = try DictionaryLoader.load(
            yaml: "ai:\n  - canonical: \"Ollama\"\n    aliases: [\"歐拉馬\"]",
            from: URL(fileURLWithPath: "global.yaml")
        )
        let override = try DictionaryLoader.load(
            yaml:
                "ai:\n  - canonical: \"Ollama\"\n    aliases: [\"歐拉馬\", \"奧拉馬\"]\n    match: phonetic",
            from: URL(fileURLWithPath: "projects/mine.yaml")
        )
        var merged = base
        merged.merge(override)
        #expect(merged.entries.count == 1)
        #expect(merged.entries[0].aliases.count == 2)
        #expect(merged.entries[0].match == .phonetic)
    }
}

@Suite("Dictionary resolution")
struct DictionaryResolutionTests {

    private func resolver() throws -> DictionaryResolver {
        try DictionaryResolver(
            dictionary: DictionaryLoader.load(
                names: ["global", "books", "people", "ai", "projects/camus"],
                in: dictionaryDirectory
            ))
    }

    @Test("substitutes a bare title for its canonical form")
    func substitutesTitle() throws {
        let result = try resolver().resolve("我昨天讀奧德賽")
        #expect(result.rendered == "我昨天讀《奧德賽》")
        #expect(result.original == "我昨天讀奧德賽")
    }

    @Test("all three titles and the concept in the acceptance sentence resolve")
    func acceptanceSubstitutions() throws {
        let result = try resolver().resolve("我昨天讀奧德賽跟鼠疫，我覺得卡繆對荒謬的處理跟異鄉人有點不同。")
        #expect(result.rendered == "我昨天讀《奧德賽》跟《鼠疫》，我覺得卡繆對「荒謬」的處理跟《異鄉人》有點不同。")
        #expect(result.original == "我昨天讀奧德賽跟鼠疫，我覺得卡繆對荒謬的處理跟異鄉人有點不同。")
    }

    @Test("resolution is idempotent")
    func idempotent() throws {
        let resolver = try resolver()
        let once = try resolver.resolve("我昨天讀奧德賽跟鼠疫")
        let twice = try resolver.resolve(once.rendered)
        #expect(once.rendered == twice.rendered)
        #expect(!twice.rendered.contains("《《"))
        #expect(!twice.rendered.contains("》》"))
    }

    @Test("a canonical form nested inside another is never matched separately")
    func nestedCanonicalIsNotRematched() throws {
        // 《奧德賽》 contains 奧德賽. Longest-match plus canonical forms in the index is what
        // prevents a second pass producing 《《奧德賽》》.
        let resolver = try resolver()
        var text = "奧德賽"
        for _ in 0..<5 {
            text = try resolver.resolve(text).rendered
        }
        #expect(text == "《奧德賽》")
    }

    @Test("text already in canonical form is annotated but not rewritten")
    func canonicalIsAnnotatedNotChanged() throws {
        let resolver = try resolver()
        let input = "我昨天讀《奧德賽》和《鼠疫》"
        let result = try resolver.resolve(input)
        #expect(result.rendered == input)
        #expect(result.original == input)
        #expect(result.segments.allSatisfy { !$0.isChange }, "nothing was actually changed")
        #expect(result.segments.contains { $0.category == "books" }, "but the spans are there")
    }

    @Test("a term the user already said correctly still gets its category")
    func canonicalTermIsCategorised() throws {
        // 卡繆 is canonical, so nothing is rewritten, but a rule still needs to know a
        // person is there. Otherwise rules would behave differently depending on whether
        // the user happened to say the canonical form or an alias.
        let result = try resolver().resolve("我覺得卡繆很有意思")
        let camus = try #require(result.segments.first { $0.text == "卡繆" })
        #expect(camus.category == "people")
        #expect(!camus.isChange)
    }

    @Test("an alias observed from a real recognition run resolves")
    func observedAlias() throws {
        // 卡妙 was produced by openai_whisper-base on synthesised audio and is recorded in
        // people.yaml as an observed alias.
        let result = try resolver().resolve("我覺得卡妙很有意思")
        #expect(result.rendered == "我覺得卡繆很有意思")
    }

    @Test("Latin aliases match regardless of case and spacing")
    func latinAliases() throws {
        let resolver = try resolver()
        #expect(try resolver.resolve("我在用 Comfy UI").rendered == "我在用 ComfyUI")
        #expect(try resolver.resolve("我在用 whisper kit").rendered == "我在用 WhisperKit")
    }

    @Test("Taiwan vocabulary is handled as ordinary alias mapping")
    func taiwanVocabulary() throws {
        // ICU's Simplified-to-Traditional transform converts glyphs but not wording, so the
        // dictionary layer carries the vocabulary difference.
        let result = try resolver().resolve("這個軟件的視頻")
        #expect(result.rendered == "這個軟體的影片")
    }

    @Test("the longest form wins when two entries overlap")
    func longestMatchWins() throws {
        let dictionary = try DictionaryLoader.load(
            yaml: """
                ai:
                  - canonical: "WhisperKit"
                    aliases: ["Whisper Kit"]
                  - canonical: "Whisper"
                    aliases: ["whisper"]
                """,
            from: URL(fileURLWithPath: "ai.yaml")
        )
        let result = try DictionaryResolver(dictionary: dictionary).resolve("我用 Whisper Kit")
        #expect(result.rendered == "我用 WhisperKit")
    }

    @Test("the resolver reports which terms a text mentions, for prompt biasing")
    func mentionedTerms() throws {
        let terms = try resolver().terms(mentionedIn: "我昨天讀奧德賽跟鼠疫，卡繆")
        let canonicals = Set(terms.map(\.canonical))
        #expect(canonicals.contains("《奧德賽》"))
        #expect(canonicals.contains("《鼠疫》"))
        #expect(canonicals.contains("卡繆"))
    }

    @Test("an empty dictionary changes nothing")
    func emptyDictionary() throws {
        let result = try DictionaryResolver(dictionary: TermDictionary()).resolve("任何文字")
        #expect(result.rendered == "任何文字")
    }
}

@Suite("Entry boundary conditions")
struct EntryBoundaryTests {

    private func resolver() throws -> DictionaryResolver {
        try DictionaryResolver(
            dictionary: DictionaryLoader.load(
                names: ["global", "books", "people", "ai", "projects/camus"],
                in: dictionaryDirectory
            ))
    }

    @Test("the named concept still gets its brackets")
    func conceptStillApplies() throws {
        #expect(
            try resolver().resolve("我覺得卡繆對荒謬的處理").rendered
                == "我覺得卡繆對「荒謬」的處理")
    }

    @Test("a term that is a prefix of an ordinary word is left alone")
    func prefixOfAnotherWordIsSkipped() throws {
        // 荒謬感 is an ordinary noun. 這種「荒謬」感 is wrong, and the system's own segmenter
        // cannot tell the difference: it splits 荒謬感 into 荒謬 and 感.
        let result = try resolver().resolve("這種荒謬感到底是從哪裡來的")
        #expect(result.rendered == "這種荒謬感到底是從哪裡來的")
        #expect(!result.rendered.contains("「"))
    }

    @Test("adjectival use does not become the named concept")
    func adjectivalUseIsSkipped() throws {
        let resolver = try resolver()
        for sentence in ["這也太荒謬了", "很荒謬", "好荒謬", "真的很荒謬"] {
            #expect(try resolver.resolve(sentence).rendered == sentence, "\(sentence)")
        }
    }

    @Test("a blocked match falls through to a shorter candidate rather than stopping the scan")
    func blockedMatchDoesNotStopTheScan() throws {
        // 荒謬 is blocked by the following 感, and the 奧德賽 later in the sentence must
        // still be found.
        let result = try resolver().resolve("那種荒謬感讓我想到奧德賽")
        #expect(result.rendered == "那種荒謬感讓我想到《奧德賽》")
    }

    @Test("boundary conditions are optional and default to empty")
    func defaultsAreEmpty() throws {
        let loaded = try DictionaryLoader.load(
            yaml: "books:\n  - canonical: \"《鼠疫》\"\n    aliases: [\"鼠疫\"]",
            from: URL(fileURLWithPath: "books.yaml")
        )
        #expect(loaded.entries[0].notFollowedBy.isEmpty)
        #expect(loaded.entries[0].notPrecededBy.isEmpty)
    }

    @Test("a homophone observed in real dictation is corrected")
    func observedHomophone() throws {
        // 簿 and 布 are pronounced identically. 剪貼布 is not a word, which is what makes
        // rewriting it safe.
        #expect(try resolver().resolve("複製到剪貼布").rendered == "複製到剪貼簿")
        #expect(try resolver().resolve("複製到剪貼簿").rendered == "複製到剪貼簿")
    }
}
