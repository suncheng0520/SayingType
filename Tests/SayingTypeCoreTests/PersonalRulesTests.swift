import Foundation
import Testing

@testable import SayingTypeCore

private let shippedRules = repositoryRoot.appendingPathComponent("rules")
private let shippedDictionary = repositoryRoot.appendingPathComponent("dictionary")

/// A folder of rule files that is gone when the test is.
private final class RulesFolder {
    let url: URL

    init(_ files: [String: String] = [:]) throws {
        url = FileManager.default.temporaryDirectory
            .appendingPathComponent("sayingtype-rules-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        for (name, text) in files {
            try text.write(
                to: url.appendingPathComponent(name), atomically: true, encoding: .utf8)
        }
    }

    deinit { try? FileManager.default.removeItem(at: url) }

    func pipeline(profile: String = "writing") throws -> Pipeline {
        try Pipeline.load(
            mode: .correct, profile: profile, dictionaries: ["global", "books", "people"],
            dictionaryDirectory: shippedDictionary, ruleDirectory: shippedRules,
            userRuleDirectory: url)
    }
}

/// 在 for 再 after 明天 and before 見: a word that is wrong only in this company.
private let seeYouTomorrow = """
    rules:
      - id: personal.see-you-tomorrow
        description: 明天在見
        match:
          regex: "(明天)在(見)"
        replace: "$1再$2"
    """

@Suite("A rule edits only what it changes")
struct SmallestEditTests {

    private func engine(_ pattern: String, _ replacement: String) -> RuleEngine {
        RuleEngine(
            ruleSet: RuleSet(rules: [
                Rule(id: "test.rule", match: RulePattern(regex: pattern), replace: replacement)
            ]))
    }

    @Test("the company a word was matched in is not part of the edit")
    func contextIsNotEdited() throws {
        let result = try engine("(明天)在(見)", "$1再$2").apply("我們明天在見吧")
        #expect(result.rendered == "我們明天再見吧")
        let changes = result.segments.filter(\.isChange)
        #expect(changes.map(\.text) == ["再"])
        #expect(changes.first?.edit?.original == "在")
    }

    @Test("a match whose replacement is itself is no edit at all")
    func nothingToChange() throws {
        let result = try engine("(明天)再(見)", "$1再$2").apply("我們明天再見吧")
        #expect(result.rendered == "我們明天再見吧")
        #expect(result.segments.filter(\.isChange).isEmpty)
    }

    @Test(
        "what is the same at both ends stays, whatever is between",
        arguments: [
            ("(明天)在(見)", "$1再$2", "明天在見", "明天再見"),
            ("因該", "應該", "我因該去", "我應該去"),
            ("時侯", "時候", "那個時侯", "那個時候"),
            // Longer, shorter, and nothing left at all.
            ("(很)高興(的)", "$1非常高興$2", "很高興的", "很非常高興的"),
            ("(嗯)+", "嗯", "嗯嗯嗯好", "嗯好"),
            ("(好)的的", "$1", "好的的", "好"),
        ])
    func ends(pattern: String, replacement: String, input: String, expected: String) throws {
        let engine = engine(pattern, replacement)
        let once = try engine.apply(input)
        #expect(once.rendered == expected)
        #expect(try engine.apply(once).rendered == expected)
    }

    private func pipeline(_ pattern: String, _ replacement: String) -> Pipeline {
        Pipeline(
            mode: .correct,
            resolver: DictionaryResolver(
                dictionary: TermDictionary(entries: [
                    DictionaryEntry(canonical: "《奧德賽》", aliases: ["奧德賽"], category: "books")
                ])),
            ruleEngine: engine(pattern, replacement))
    }

    /// The case this exists for. The whole match used to be the edit, the dictionary's
    /// term was inside it, and a rule may not edit one: the correction silently did not
    /// happen in exactly the sentences where the dictionary had been at work.
    @Test("a rule may be matched against a dictionary term it does not change")
    func contextMayBeATerm() throws {
        let result = try pipeline("(《奧德賽》的)時侯", "$1時候").run("我讀奧德賽的時侯想到一件事")
        #expect(result.rendered == "我讀《奧德賽》的時候想到一件事")
    }

    @Test("and still may not change the term")
    func theTermIsStillProtected() throws {
        let result = try pipeline("《奧德賽》(的時候)", "《伊利亞德》$1").run("我讀奧德賽的時候")
        #expect(result.rendered == "我讀《奧德賽》的時候")
    }
}

@Suite("What is wrong with a rule is found when it is loaded")
struct RuleFaultTests {

    private func rule(regex: String? = nil, literal: String? = nil, replace: String) -> Rule {
        Rule(id: "test.rule", match: RulePattern(literal: literal, regex: regex), replace: replace)
    }

    @Test(
        "a rule the engine would get wrong",
        arguments: [
            // Does not compile: thrown on every sentence, if it were let through.
            ("(明天", "再", "pattern"),
            // The pattern has two groups, and a third is replaced with nothing.
            ("(明天)在(見)", "$1再$3", "group 3"),
            ("明天在見", "$1再", "group 1"),
            // How most other tools write a group. Read here as the digit.
            ("(明天)在(見)", "\\1再\\2", "$1"),
        ])
    func faults(pattern: String, replacement: String, mentions: String) throws {
        let fault = try #require(RuleLoader.fault(in: rule(regex: pattern, replace: replacement)))
        #expect(fault.contains(mentions))
    }

    @Test("a rule that looks for nothing")
    func nothingToLookFor() {
        #expect(RuleLoader.fault(in: rule(replace: "再")) != nil)
    }

    @Test(
        "rules that are sound",
        arguments: [
            ("(明天)在(見)", "$1再$2"),
            ("(明天)在(見)", "$0"),
            // A dollar sign and a backslash meant as themselves.
            ("五元", "5\\$"),
            ("斜線", "\\\\"),
            ("(?<=\\p{Han})(?=[A-Za-z])", " "),
        ])
    func sound(pattern: String, replacement: String) {
        #expect(RuleLoader.fault(in: rule(regex: pattern, replace: replacement)) == nil)
    }

    @Test("a literal is never read as a pattern")
    func literals() {
        #expect(RuleLoader.fault(in: rule(literal: "(明天", replace: "\\1")) == nil)
    }

    @Test("a file with such a rule does not load, and says which rule")
    func fileDoesNotLoad() {
        let yaml = """
            rules:
              - id: personal.broken
                match:
                  regex: "(明天"
                replace: "再"
            """
        #expect {
            try RuleLoader.load(yaml: yaml, from: URL(fileURLWithPath: "/tmp/my-rules.yaml"))
        } throws: { error in
            "\(error)".contains("personal.broken") && "\(error)".contains("my-rules.yaml")
        }
    }

    @Test(
        "every shipped rule file is sound", arguments: ["default", "writing", "coding", "chat"])
    func shipped(profile: String) throws {
        let rules = try RuleLoader.load(profile: profile, in: shippedRules)
        #expect(!rules.rules.isEmpty)
        #expect(rules.rules.allSatisfy { RuleLoader.fault(in: $0) == nil })
    }
}

@Suite("A person's own rules")
struct PersonalRulesTests {

    @Test(
        "they apply whatever the profile",
        arguments: ["default", "writing", "coding", "chat"])
    func everyProfile(profile: String) throws {
        let folder = try RulesFolder(["my-rules.yaml": seeYouTomorrow])
        let pipeline = try folder.pipeline(profile: profile)
        #expect(pipeline.problems.isEmpty)
        #expect(try pipeline.run("我們明天在見").rendered == "我們明天再見")
        // And only where the rule says.
        #expect(try pipeline.run("我明天在家").rendered == "我明天在家")
    }

    /// The rule is written against a full-width comma. What was said had a half-width one,
    /// which a shipped rule makes full-width; so the person's rule has to come after it.
    @Test("they run after the shipped rules")
    func afterTheShippedRules() throws {
        let folder = try RulesFolder([
            "my-rules.yaml": """
            rules:
              - id: personal.after-a-comma
                match:
                  regex: "(明天)在(見，)"
                replace: "$1再$2"
            """
        ])
        #expect(try folder.pipeline().run("我們明天在見,好嗎").rendered == "我們明天再見，好嗎")
    }

    @Test("the pipeline's own output is left as it is")
    func idempotent() throws {
        let pipeline = try RulesFolder(["my-rules.yaml": seeYouTomorrow]).pipeline()
        let once = try pipeline.run("我們明天在見，我讀奧德賽").rendered
        #expect(once == "我們明天再見，我讀《奧德賽》")
        #expect(try pipeline.run(once).rendered == once)
    }

    @Test("files are read in name order, and a later one replaces a rule of an earlier one")
    func nameOrder() throws {
        let folder = try RulesFolder([
            "imported-notes.yaml": seeYouTomorrow,
            "my-rules.yaml": seeYouTomorrow.replacingOccurrences(of: "$1再$2", with: "$1才$2"),
        ])
        #expect(try folder.pipeline().run("我們明天在見").rendered == "我們明天才見")
    }

    @Test("a later file can switch off a rule of an earlier one")
    func switchingOff() throws {
        let folder = try RulesFolder([
            "imported-notes.yaml": seeYouTomorrow,
            "my-rules.yaml": "disable: [personal.see-you-tomorrow]\n",
        ])
        let pipeline = try folder.pipeline()
        #expect(pipeline.problems.isEmpty)
        #expect(try pipeline.run("我們明天在見").rendered == "我們明天在見")
    }

    @Test("and a shipped rule too")
    func switchingOffAShippedRule() throws {
        let sentence = "我在university上課"
        #expect(try RulesFolder().pipeline().run(sentence).rendered == "我在 university 上課")
        let folder = try RulesFolder(["my-rules.yaml": "disable: [spacing.han-then-latin]\n"])
        #expect(try folder.pipeline().run(sentence).rendered == "我在university 上課")
    }

    /// A person's own file is edited by hand. A slip in one must not cost them what they
    /// have just said, and must not pass unnoticed either.
    @Test(
        "a file that cannot be used is left out and named, and the rest goes on",
        arguments: [
            // Not YAML.
            "rules: [\n  - id: {",
            // A pattern that does not compile.
            "rules:\n  - id: personal.broken\n    match:\n      regex: \"(明天\"\n    replace: 再\n",
            // The same rule twice.
            "rules:\n  - {id: a, match: {literal: x}, replace: y}\n"
                + "  - {id: a, match: {literal: x}, replace: z}\n",
        ])
    func brokenFile(text: String) throws {
        let folder = try RulesFolder(["broken.yaml": text, "my-rules.yaml": seeYouTomorrow])
        let pipeline = try folder.pipeline()
        #expect(pipeline.problems.map(\.file) == ["broken.yaml"])
        #expect(pipeline.problems.first?.detail.isEmpty == false)
        #expect(try pipeline.run("我們明天在見,好嗎").rendered == "我們明天再見，好嗎")
    }

    @Test("a folder that is not there is nothing to report")
    func noFolder() throws {
        let nowhere = FileManager.default.temporaryDirectory
            .appendingPathComponent("sayingtype-none-\(UUID().uuidString)")
        let pipeline = try Pipeline.load(
            mode: .correct, profile: "writing", dictionaries: ["global"],
            dictionaryDirectory: shippedDictionary, ruleDirectory: shippedRules,
            userRuleDirectory: nowhere)
        #expect(pipeline.problems.isEmpty)
        let shipped = try RuleLoader.load(profile: "writing", in: shippedRules)
        #expect(pipeline.ruleEngine.ruleSet == shipped)
    }

    @Test("files that are not rule files are not read")
    func otherFiles() throws {
        let folder = try RulesFolder([
            "notes.txt": "rules: [", ".hidden.yaml": "rules: [", "my-rules.yaml": seeYouTomorrow,
        ])
        #expect(try folder.pipeline().problems.isEmpty)
    }
}

@Suite("Corrections that depend on their company become rules")
struct ContextRuleImportTests {

    private typealias ContextRule = VocabularyImporter.ContextRule

    private let corrections = """
        simple_replacements:
          - { from: "因該", to: "應該" }
        context_replacements:
          # 在 is a word. It is wrong only between these two.
          - pattern: "(明天)在(見)"
            replace: "\\\\1再\\\\2"
            note: "明天在見"
          - pattern: "時侯(到了|還沒到)"
            replace: "時候\\\\1"
        """

    @Test("they are read as they were written")
    func parsing() throws {
        let parsed = try VocabularyImporter.parseCorrections(yaml: corrections)
        #expect(parsed.corrections.count == 1)
        #expect(
            parsed.contextRules == [
                ContextRule(pattern: "(明天)在(見)", replace: "\\1再\\2", note: "明天在見"),
                ContextRule(pattern: "時侯(到了|還沒到)", replace: "時候\\1"),
            ])
    }

    @Test("each becomes a rule the engine reads")
    func converting() throws {
        let parsed = try VocabularyImporter.parseCorrections(yaml: corrections)
        let outcome = VocabularyImporter.convert(contextRules: parsed.contextRules, name: "notes")
        #expect(outcome.skipped.isEmpty)
        #expect(outcome.rules.map(\.replace) == ["$1再$2", "時候$1"])
        #expect(outcome.rules.map(\.description) == ["明天在見", ""])
        #expect(outcome.rules.allSatisfy { $0.id.hasPrefix("imported.notes.") })

        let engine = RuleEngine(ruleSet: RuleSet(rules: outcome.rules))
        #expect(try engine.apply("我們明天在見，時侯到了").rendered == "我們明天再見，時候到了")
        #expect(try engine.apply("我明天在家，那個時侯").rendered == "我明天在家，那個時侯")
    }

    @Test(
        "a replacement is rewritten from one notation to the other",
        arguments: [
            ("\\1再\\2", "$1再$2"),
            ("\\g<1>再\\g<2>", "$1再$2"),
            ("\\12", "$12"),
            // Meant literally there, and so escaped here.
            ("5$", "5\\$"),
            ("a\\\\b", "a\\\\b"),
            ("一行\\n二行", "一行\n二行"),
            ("", ""),
        ])
    func templates(python: String, expected: String) {
        #expect(VocabularyImporter.template(fromPython: python) == expected)
    }

    @Test("a group named by name is not guessed at")
    func namedReference() {
        #expect(VocabularyImporter.template(fromPython: "\\g<day>再") == nil)
    }

    @Test("a named group in the pattern is carried over")
    func namedGroup() throws {
        let outcome = VocabularyImporter.convert(
            contextRules: [ContextRule(pattern: "(?P<day>明天)在(見)", replace: "\\1再\\2")],
            name: "notes")
        let rule = try #require(outcome.rules.first)
        #expect(rule.match.regex == "(?<day>明天)在(見)")
        #expect(
            try RuleEngine(ruleSet: RuleSet(rules: [rule])).apply("明天在見").rendered == "明天再見")
    }

    @Test("what cannot be carried over is reported with the reason")
    func skipped() {
        let outcome = VocabularyImporter.convert(
            contextRules: [
                ContextRule(pattern: "", replace: "再", note: "no pattern"),
                ContextRule(pattern: "(明天", replace: "再"),
                ContextRule(pattern: "(明天)在", replace: "\\1再\\2"),
                ContextRule(pattern: "(明天)在", replace: "\\g<day>再"),
                ContextRule(pattern: "嗯*", replace: ""),
                ContextRule(pattern: "(明天)在(見)", replace: "\\1再\\2"),
                ContextRule(pattern: "(明天)在(見)", replace: "\\1再\\2"),
            ],
            name: "notes")
        #expect(outcome.rules.count == 1)
        let reasons = outcome.skipped.map(\.reason)
        #expect(reasons.count == 6)
        #expect(reasons[0].contains("no pattern"))
        #expect(reasons[1].contains("regular expression"))
        #expect(reasons[2].contains("group 2"))
        #expect(reasons[3].contains("by name"))
        #expect(reasons[4].contains("nothing"))
        #expect(reasons[5].contains("more than once"))
    }

    /// A person switches a rule off by naming it, in a file the import never touches. So
    /// the name has to be the same after the source is added to or put in another order.
    @Test("a rule keeps its identifier wherever it is in the source")
    func identifiers() {
        let first = ContextRule(pattern: "(明天)在(見)", replace: "\\1再\\2")
        let second = ContextRule(pattern: "時侯(到了)", replace: "時候\\1")
        let forwards = VocabularyImporter.convert(contextRules: [first, second], name: "notes")
        let backwards = VocabularyImporter.convert(contextRules: [second, first], name: "notes")
        #expect(forwards.rules.map(\.id) == backwards.rules.map(\.id).reversed())
        #expect(Set(forwards.rules.map(\.id)).count == 2)
        // The same on every run and every machine, so it is written down.
        #expect(VocabularyImporter.fingerprint("") == "811c9dc5")
        #expect(VocabularyImporter.fingerprint("a") == "e40c292c")
    }

    @Test("the file written is read back as the same rules")
    func roundTrip() throws {
        let outcome = VocabularyImporter.convert(
            contextRules: [
                ContextRule(pattern: "(明天)在(見)", replace: "\\1再\\2", note: "說 \"再見\" 的時候"),
                ContextRule(pattern: "(\\d+)元\\s*整", replace: "\\1 元\\n整"),
            ],
            name: "notes")
        #expect(outcome.rules.count == 2)
        let text = VocabularyImporter.render(outcome.rules, header: ["Generated.", "", "Twice."])
        #expect(text.hasPrefix("# Generated.\n#\n# Twice.\n"))
        let loaded = try RuleLoader.load(yaml: text, from: URL(fileURLWithPath: "/tmp/x.yaml"))
        #expect(loaded.rules == outcome.rules)
    }

    @Test("no rules is still a file that loads")
    func empty() throws {
        let text = VocabularyImporter.render([Rule](), header: ["Generated."])
        let loaded = try RuleLoader.load(yaml: text, from: URL(fileURLWithPath: "/tmp/x.yaml"))
        #expect(loaded.rules.isEmpty)
    }

    @Test("the imported file works as a person's own rules")
    func inThePipeline() throws {
        let parsed = try VocabularyImporter.parseCorrections(yaml: corrections)
        let outcome = VocabularyImporter.convert(contextRules: parsed.contextRules, name: "notes")
        let folder = try RulesFolder([
            "imported-notes.yaml": VocabularyImporter.render(outcome.rules)
        ])
        let pipeline = try folder.pipeline()
        #expect(pipeline.problems.isEmpty)
        #expect(try pipeline.run("我們明天在見,時侯到了").rendered == "我們明天再見，時候到了")
    }
}
