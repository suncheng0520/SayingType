import Foundation
import SayingTypeCore
import Testing

@testable import SayingTypePhone

@Suite("What a person chose on the phone: which recogniser, and the full stop")
struct PhoneSettingsTests {

    /// A store of this test's own, gone when it ends.
    private final class Store {
        let name = "sayingtype-test-\(UUID().uuidString)"
        let defaults: UserDefaults
        init() { defaults = UserDefaults(suiteName: name)! }
        deinit { defaults.removePersistentDomain(forName: name) }
        var saved: [String: Any] { defaults.persistentDomain(forName: name) ?? [:] }
    }

    private let store = Store()
    private var settings: PhoneSettings { PhoneSettings(defaults: store.defaults) }

    @Test("somebody who never chose has the built-in recogniser, the full stop, and nothing saved")
    func neverChose() {
        #expect(settings.recogniser == .builtIn)
        #expect(settings.endsWithFullStop)
        #expect(settings.enabledRules == PhoneSettings.fillerRules)
        #expect(store.saved.isEmpty)
    }

    @Test("the model, once chosen, is still chosen by a settings made afresh")
    func choosing() {
        settings.recogniser = .model
        #expect(PhoneSettings(defaults: store.defaults).recogniser == .model)
        #expect(store.saved.keys.sorted() == ["recogniser"])
        #expect(store.saved["recogniser"] as? String == "qwen3-asr-0.6b")
    }

    @Test("going back to the built-in recogniser leaves nothing saved")
    func goingBack() {
        settings.recogniser = .model
        settings.endsWithFullStop = false
        settings.recogniser = .builtIn
        settings.endsWithFullStop = true
        #expect(settings.recogniser == .builtIn)
        #expect(store.saved.isEmpty)
    }

    @Test(
        "what is saved and is no recogniser this version knows is the built-in one",
        arguments: ["", "whisper", "Qwen3-ASR-0.6B", "built in"])
    func unknown(saved: String) {
        store.defaults.set(saved, forKey: "recogniser")
        #expect(settings.recogniser == .builtIn)
    }

    @Test("something saved under the key that is no name at all is the built-in one too")
    func notAName() {
        store.defaults.set(["qwen3-asr-0.6b"], forKey: "recogniser")
        #expect(settings.recogniser == .builtIn)
        store.defaults.set(7, forKey: "recogniser")
        #expect(settings.recogniser == .builtIn)
    }

    @Test(
        "the full stop switched off asks for the rule that leaves it off as well, and on does not")
    func fullStop() {
        settings.endsWithFullStop = false
        #expect(!PhoneSettings(defaults: store.defaults).endsWithFullStop)
        #expect(
            settings.enabledRules == PhoneSettings.fillerRules + ["punctuation.final-full-stop"])
        #expect(store.saved.keys.sorted() == ["dropsFinalFullStop"])
        settings.endsWithFullStop = true
        #expect(settings.enabledRules == PhoneSettings.fillerRules)
    }

    @Test("the two do not touch each other")
    func independent() {
        settings.endsWithFullStop = false
        #expect(settings.recogniser == .builtIn)
        settings.recogniser = .model
        #expect(!settings.endsWithFullStop)
        settings.endsWithFullStop = true
        #expect(settings.recogniser == .model)
    }

    private static let repository = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent()  // SayingTypePhoneTests
        .deletingLastPathComponent()  // Tests
        .deletingLastPathComponent()

    @Test("the names written out here are the core's own")
    func theCoresNames() {
        #expect(PhoneSettings.fillerRules == Rule.fillers)
        #expect(PhoneSettings.fullStopRule == Rule.finalFullStop)
    }

    /// The pipeline as the app loads it, from the shipped files, with what these settings
    /// ask for and no file of a person's own.
    private func written(_ said: String) throws -> String {
        let pipeline = try Pipeline.load(
            mode: .correct, profile: "writing", dictionaries: [],
            dictionaryDirectory: Self.repository.appendingPathComponent("dictionary"),
            ruleDirectory: Self.repository.appendingPathComponent("rules"),
            enabledRules: settings.enabledRules)
        return try pipeline.run(said).rendered
    }

    @Test(
        "on a phone where nobody chose anything, what is said while thinking is not written",
        arguments: [
            ("嗯，我明天會到。", "我明天會到。"),
            ("我想做一個呃學英文的東西。", "我想做一個學英文的東西。"),
            ("就是就是就是這樣。", "就是這樣。"),
            ("我我我不知道。", "我不知道。"),
        ])
    func fillers(said: String, expected: String) throws {
        #expect(try written(said) == expected)
    }

    @Test(
        "and what only looks like it is",
        arguments: [
            "嗯。", "你看看這個。", "真的真的很好。", "他告訴我們，我們可以走了。",
            "一個一個來。",
        ])
    func notFillers(said: String) throws {
        #expect(try written(said) == said)
    }

    @Test("with the full stop off as well, both are done")
    func both() throws {
        settings.endsWithFullStop = false
        #expect(try written("嗯，就是就是這樣。") == "就是這樣")
    }

    @Test(
        "every rule it may ask for is one the shipped rules have, and one that waits to be asked",
        arguments: PhoneSettings.fillerRules + [PhoneSettings.fullStopRule])
    func ruleExists(identifier: String) throws {
        let rules = Self.repository.appendingPathComponent("rules/default.yaml")
        let lines = try String(contentsOf: rules, encoding: .utf8)
            .split(separator: "\n", omittingEmptySubsequences: false)
        let start = try #require(lines.firstIndex { $0.contains("- id: \(identifier)") })
        // The rule's own lines: up to the next rule.
        let own = lines[(start + 1)...].prefix { !$0.contains("- id:") }
        #expect(own.contains { $0.contains("enabled: false") })
    }
}
