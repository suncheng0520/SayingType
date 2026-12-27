import Foundation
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
        #expect(settings.enabledRules.isEmpty)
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

    @Test("the full stop switched off asks for the rule that leaves it off, and on asks for none")
    func fullStop() {
        settings.endsWithFullStop = false
        #expect(!PhoneSettings(defaults: store.defaults).endsWithFullStop)
        #expect(settings.enabledRules == ["punctuation.final-full-stop"])
        #expect(store.saved.keys.sorted() == ["dropsFinalFullStop"])
        settings.endsWithFullStop = true
        #expect(settings.enabledRules.isEmpty)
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

    @Test("the rule it asks for is one the shipped rules have, and one that waits to be asked")
    func ruleExists() throws {
        let rules = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()  // SayingTypePhoneTests
            .deletingLastPathComponent()  // Tests
            .deletingLastPathComponent()
            .appendingPathComponent("rules/default.yaml")
        let lines = try String(contentsOf: rules, encoding: .utf8)
            .split(separator: "\n", omittingEmptySubsequences: false)
        let start = try #require(
            lines.firstIndex { $0.contains("- id: \(PhoneSettings.fullStopRule)") })
        // The rule's own lines: up to the next rule.
        let own = lines[(start + 1)...].prefix { !$0.contains("- id:") }
        #expect(own.contains { $0.contains("enabled: false") })
    }
}
