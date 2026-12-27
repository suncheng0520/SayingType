import Foundation
import Testing

@testable import SayingTypeCore

@Suite("Pinyin")
struct PinyinTests {

    @Test("syllables carry initial, final and tone")
    func decomposition() {
        let syllables = Pinyin.syllables(of: "奧德賽")
        #expect(syllables.count == 3)
        #expect(syllables[0] == Syllable(initial: "", final: "ao", tone: 4))
        #expect(syllables[1] == Syllable(initial: "d", final: "e", tone: 2))
        #expect(syllables[2] == Syllable(initial: "s", final: "ai", tone: 4))
    }

    @Test("zh, ch and sh win over z, c and s")
    func multiLetterInitials() {
        #expect(Pinyin.syllables(of: "ství").isEmpty == false)
        #expect(Pinyin.syllables(of: "重")[0].initial == "zh")
        #expect(Pinyin.syllables(of: "書")[0].initial == "sh")
        #expect(Pinyin.syllables(of: "茶")[0].initial == "ch")
    }

    @Test("the transform is a consistent hash, not correct pinyin")
    func knownPolyphoneLimitation() {
        // 音樂 is yīn yuè. ICU returns lè, because it applies one default reading per
        // character with no context. That is fine here and fatal anywhere user-facing:
        // both sides of a comparison pass through the same transform, so the error cancels.
        let syllables = Pinyin.syllables(of: "音樂")
        #expect(
            syllables[1].final == "e", "documented limitation; if this changes, so can the docs")
    }

    @Test("Latin text passes through as zero-initial syllables")
    func latinPassesThrough() {
        #expect(!Pinyin.syllables(of: "Ollama").isEmpty)
    }

    @Test("the coarse key ignores tone")
    func coarseKey() {
        #expect(Pinyin.coarseKey(of: "奧德賽") == Pinyin.coarseKey(of: "奧德塞"))
        #expect(Pinyin.coarseKey(of: "奧德賽") != Pinyin.coarseKey(of: "卡繆"))
    }
}

@Suite("Phonetic similarity")
struct PhoneticSimilarityTests {

    private let matcher = PhoneticMatcher()

    @Test("terms that differ only by tone score very high")
    func toneOnlyDifference() {
        #expect(matcher.similarity("奧德塞", "奧德賽") > 0.9)
    }

    @Test("the pairs this project must fix score above the candidate threshold")
    func realCorrections() {
        let pairs = [("卡謬", "卡繆"), ("歐拉馬", "奧拉馬"), ("奧的賽", "奧德賽")]
        for (heard, canonical) in pairs {
            let score = matcher.similarity(heard, canonical)
            #expect(
                score >= PhoneticMatcher.candidateThreshold, "\(heard) ~ \(canonical): \(score)")
        }
    }

    @Test("unrelated terms score low")
    func unrelatedTerms() {
        #expect(matcher.similarity("卡繆", "沙特") < 0.5)
        #expect(matcher.similarity("尼采", "尼泊爾") < 0.6)
    }

    @Test("similarity alone cannot separate the classes, which is why the guards exist")
    func theCentralProblem() {
        // This is the measurement the whole design rests on. 鼠疫 against 數億 is a pair we
        // must NOT change, and it outscores 卡謬 against 卡繆, which we must. No threshold
        // sits between them. If this ever stops being true, the guards can be revisited.
        let mustNotChange = matcher.similarity("鼠疫", "數億")
        let mustChange = matcher.similarity("卡謬", "卡繆")
        #expect(mustNotChange > mustChange, "the classes are not linearly separable")
    }

    @Test("similarity is symmetric and reflexive")
    func metricProperties() {
        #expect(matcher.similarity("奧德賽", "奧德賽") == 1)
        #expect(matcher.similarity("卡謬", "卡繆") == matcher.similarity("卡繆", "卡謬"))
        #expect(matcher.similarity("", "卡繆") == 0)
    }
}

@Suite("Phonetic guards")
struct PhoneticGuardTests {

    private let matcher = PhoneticMatcher()

    private func entry(_ canonical: String, _ policy: MatchPolicy) -> DictionaryEntry {
        DictionaryEntry(canonical: canonical, match: policy, category: "test")
    }

    @Test("the system segmenter recognises ordinary words")
    func lexicalWordDetection() {
        // The words that must be protected.
        #expect(PhoneticMatcher.isSingleLexicalWord("數億"))
        #expect(PhoneticMatcher.isSingleLexicalWord("樹葉"))
        // Recognition noise that is not a word.
        #expect(!PhoneticMatcher.isSingleLexicalWord("奧的賽"))
        #expect(!PhoneticMatcher.isSingleLexicalWord("書意"))
    }

    @Test("an entry that did not opt in is never matched by sound")
    func exactOnlyEntriesAreNeverPhonetic() {
        let decision = matcher.decide(
            heard: "數義", entry: entry("《鼠疫》", .exact), score: 0.99, runnerUp: 0
        )
        #expect(decision == .reject)
    }

    @Test("a short term is suggested rather than applied")
    func shortTermsAreOnlySuggested() {
        let decision = matcher.decide(
            heard: "卡謬", entry: entry("卡繆", .phonetic), score: 0.99, runnerUp: 0
        )
        guard case .suggest(_, let reason) = decision else {
            Issue.record("expected a suggestion, got \(decision)")
            return
        }
        #expect(reason.contains("syllables"))
    }

    @Test("a close runner-up downgrades a match to a suggestion")
    func crowdedCandidatesAreSuggested() {
        let decision = matcher.decide(
            heard: "奧的賽", entry: entry("《奧德賽》", .phonetic), score: 0.95, runnerUp: 0.94
        )
        guard case .suggest(_, let reason) = decision else {
            Issue.record("expected a suggestion, got \(decision)")
            return
        }
        #expect(reason.contains("almost as close"))
    }

    @Test("text that is already an ordinary word is suggested, never rewritten")
    func ordinaryWordsAreSuggested() {
        // Long enough and high enough, but it is a real word, so the user probably said it.
        let decision = matcher.decide(
            heard: "一下子", entry: entry("一夏子", .phonetic), score: 0.95, runnerUp: 0
        )
        if case .apply = decision {
            Issue.record("an ordinary word must not be silently replaced")
        }
    }

    @Test("a long, distinctive, clearly-winning candidate is applied")
    func theCaseThatShouldApply() {
        let decision = matcher.decide(
            heard: "奧的賽", entry: entry("《奧德賽》", .phonetic), score: 0.95, runnerUp: 0.4
        )
        guard case .apply = decision else {
            Issue.record("expected apply, got \(decision)")
            return
        }
    }

    @Test("a score below the candidate threshold is rejected outright")
    func lowScoresAreRejected() {
        let decision = matcher.decide(
            heard: "完全不同", entry: entry("《奧德賽》", .phonetic), score: 0.3, runnerUp: 0
        )
        #expect(decision == .reject)
    }
}

@Suite("Phonetic resolution")
struct PhoneticResolutionTests {

    private func resolver(phonetic: Bool) throws -> DictionaryResolver {
        let dictionary = try DictionaryLoader.load(
            names: ["global", "books", "people", "ai", "projects/camus"],
            in: dictionaryDirectory
        )
        return DictionaryResolver(
            dictionary: dictionary,
            phonetics: phonetic ? PhoneticMatcher() : nil
        )
    }

    @Test("phonetic matching is off unless the resolver is given a matcher")
    func offByDefault() throws {
        let result = try resolver(phonetic: false).resolve("我讀澳德賽")
        #expect(result.rendered == "我讀澳德賽")
        #expect(result.suggestions.isEmpty)
    }

    @Test("an unlisted mishearing of a distinctive title is corrected")
    func correctsUnlistedMishearing() throws {
        // 澳德賽 is not an alias in books.yaml, so exact matching cannot reach it, and it is
        // pronounced exactly like 奧德賽.
        let result = try resolver(phonetic: true).resolve("我昨天讀澳德賽")
        #expect(result.rendered == "我昨天讀《奧德賽》")
    }

    @Test("a mishearing that is merely close becomes a suggestion, not an edit")
    func distantMishearingIsOnlySuggested() throws {
        // 奧德瑟 shares two syllables with 奧德賽 and differs in the third by more than a
        // tone. That is close enough to notice and not close enough to act on alone.
        let result = try resolver(phonetic: true).resolve("我昨天讀奧德瑟")
        #expect(result.rendered == "我昨天讀奧德瑟", "the text must be left as the user said it")
        #expect(result.suggestions.contains { $0.proposed == "《奧德賽》" })
    }

    @Test("an ordinary word is never silently replaced, however close it sounds")
    func ordinaryWordsSurvive() throws {
        // 數億 sounds nearly identical to 鼠疫 and is a real word the user may well have said.
        let result = try resolver(phonetic: true).resolve("那裡有數億隻老鼠")
        #expect(result.rendered.contains("數億"))
        #expect(!result.rendered.contains("鼠疫"))
    }

    @Test("an exact-only entry is not reachable by sound")
    func exactOnlyIsUnreachable() throws {
        // 《鼠疫》 declares match: exact precisely because it collides with common words.
        let result = try resolver(phonetic: true).resolve("我讀了蜀翼")
        #expect(!result.rendered.contains("鼠疫"))
    }

    @Test("resolution stays idempotent with phonetics on")
    func stillIdempotent() throws {
        let resolver = try resolver(phonetic: true)
        var text = "我昨天讀澳德賽跟鼠疫"
        for _ in 0..<4 {
            text = try resolver.resolve(text).rendered
        }
        #expect(text == "我昨天讀《奧德賽》跟《鼠疫》")
        #expect(!text.contains("《《"))
    }

    @Test("a phonetic match never swallows the punctuation next to it")
    func punctuationSurvives() throws {
        // Regression. Punctuation carries no syllables, so `奧得賽。` scored exactly as
        // `奧得賽` did, the window took both, and the sentence lost its full stop. With a
        // comma the comma simply disappeared. Deleting punctuation the user dictated is the
        // kind of silent rewriting this project exists not to do.
        let resolver = try resolver(phonetic: true)
        #expect(try resolver.resolve("我昨天讀奧得賽。").rendered == "我昨天讀《奧德賽》。")
        #expect(try resolver.resolve("我讀奧得賽，很好看").rendered == "我讀《奧德賽》，很好看")
        #expect(try resolver.resolve("奧得賽！").rendered == "《奧德賽》！")
    }

    @Test("a phonetic match never spans a space")
    func windowsDoNotCrossSpaces() throws {
        let resolver = try resolver(phonetic: true)
        let result = try resolver.resolve("奧得 賽")
        #expect(result.rendered.contains(" "), "the space must survive")
    }

    @Test("nothing the pipeline does may remove characters the user dictated")
    func noSilentDeletion() throws {
        // A blunt guard over the whole layer: every punctuation mark in the input has to
        // still be there in the output, whatever else changed.
        let resolver = try resolver(phonetic: true)
        let inputs = [
            "我昨天讀奧得賽。",
            "我讀奧得賽，很好看",
            "奧得賽？真的嗎！",
            "他說：「奧得賽」",
        ]
        for input in inputs {
            let rendered = try resolver.resolve(input).rendered
            for mark in input where "。，？！：、；".contains(mark) {
                #expect(rendered.contains(mark), "\(input) lost \(mark)")
            }
        }
    }

    @Test("a phonetic edit records how sure it was")
    func certaintyIsRecorded() throws {
        let result = try resolver(phonetic: true).resolve("我昨天讀澳德賽")
        let edited = try #require(result.segments.first { $0.isChange })
        guard case .phonetic = edited.edit?.certainty else {
            Issue.record(
                "expected a phonetic certainty, got \(String(describing: edited.edit?.certainty))")
            return
        }
    }

    @Test("a sound-alike lands on its own characters when a term before it changed length")
    func soundAlikeAfterATermThatChangedLength() throws {
        // Regression. Where a sound-alike stands was found in the text as given, and the
        // edit was then made in the text after the exact terms had been written, which is
        // two characters longer for every title before it. The edit was that much early,
        // over whatever stood there, and left the tail of the word it meant: 鼠疫去澳德賽
        // came out 《鼠疫《奧德賽》德賽. Nothing had a sentence with both kinds in it, in
        // that order.
        let resolver = try resolver(phonetic: true)
        #expect(try resolver.resolve("鼠疫去澳德賽").rendered == "《鼠疫》去《奧德賽》")
        #expect(try resolver.resolve("鼠疫之後讀澳德賽兩次").rendered == "《鼠疫》之後讀《奧德賽》兩次")
        #expect(
            try resolver.resolve("讀鼠疫跟異鄉人，再讀澳德賽").rendered
                == "讀《鼠疫》跟《異鄉人》，再讀《奧德賽》")
        // A term written shorter than it was heard moves what follows the other way, and
        // here past the end of the text, which threw.
        #expect(try resolver.resolve("用 Whisper Kit 讀澳德賽").rendered == "用 WhisperKit 讀《奧德賽》")
        // And one of each on both sides.
        #expect(
            try resolver.resolve("澳德賽跟鼠疫，還有奧得賽").rendered
                == "《奧德賽》跟《鼠疫》，還有《奧德賽》")
    }

    @Test("a sound-alike's record says what was heard, whatever came before it")
    func soundAlikeRecordsWhatWasHeard() throws {
        let result = try resolver(phonetic: true).resolve("鼠疫之後讀澳德賽")
        let edited = try #require(
            result.segments.first { segment in
                if case .phonetic = segment.edit?.certainty { return true }
                return false
            })
        #expect(edited.text == "《奧德賽》")
        #expect(edited.edit?.original == "澳德賽")
    }

    @Test("a suggestion stands on the word it is about, whatever came before it")
    func suggestionStandsOnItsOwnWord() throws {
        // A suggestion changes nothing, so its place is all it has. It is given in the
        // text as the resolver leaves it, which the title before it has made longer.
        let result = try resolver(phonetic: true).resolve("鼠疫之後讀奧德瑟")
        #expect(result.rendered == "《鼠疫》之後讀奧德瑟")
        let suggestion = try #require(result.suggestions.first { $0.proposed == "《奧德賽》" })
        #expect(String(Array(result.rendered)[suggestion.offsets]) == "奧德瑟")
        #expect(suggestion.edit.original == "奧德瑟")
    }
}
