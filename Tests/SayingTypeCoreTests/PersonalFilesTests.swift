import Foundation
import Testing

@testable import SayingTypeCore

private let shippedRules = repositoryRoot.appendingPathComponent("rules")
private let shippedDictionary = repositoryRoot.appendingPathComponent("dictionary")

/// A person's two folders, gone when the test is.
private final class OwnFolders {
    let root: URL
    var dictionary: URL { root.appendingPathComponent("dictionary", isDirectory: true) }
    var rules: URL { root.appendingPathComponent("rules", isDirectory: true) }

    init() throws {
        root = FileManager.default.temporaryDirectory
            .appendingPathComponent("sayingtype-own-\(UUID().uuidString)", isDirectory: true)
        for folder in [dictionary, rules, dictionary.appendingPathComponent("projects")] {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        }
    }

    deinit { try? FileManager.default.removeItem(at: root) }

    func write(_ text: String, to path: String) throws {
        try text.write(to: root.appendingPathComponent(path), atomically: true, encoding: .utf8)
    }

    func pipeline() throws -> Pipeline {
        try Pipeline.load(
            mode: .correct, profile: "writing", dictionaries: ["global", "books", "people"],
            dictionaryDirectory: shippedDictionary, ruleDirectory: shippedRules,
            userDictionaryDirectory: dictionary, userRuleDirectory: rules)
    }

    var stamp: PersonalFilesStamp { PersonalFilesStamp(dictionary: dictionary, rules: rules) }
}

private let machines = """
    machines:
      - canonical: "三號機"
        aliases: ["三號雞"]
    """

private let anywhere = URL(fileURLWithPath: "/own.yaml")

@Suite("A person's own dictionary files")
struct PersonalDictionaryTests {

    @Test("a file that cannot be read as a dictionary is left out and named, and the rest is used")
    func aBrokenFileIsLeftOut() throws {
        let own = try OwnFolders()
        try own.write(machines, to: "dictionary/machines.yaml")
        try own.write("machines:\n  - canonical: \"四號機\n", to: "dictionary/broken.yaml")

        // It used to throw here, and the sentence just spoken was lost with it.
        let pipeline = try own.pipeline()
        #expect(try pipeline.run("三號雞跟奧德賽").rendered == "三號機跟《奧德賽》")
        #expect(pipeline.problems.map(\.kind) == [.dictionary])
        #expect(pipeline.problems.map(\.file) == ["broken.yaml"])
        #expect(pipeline.problems.first?.detail.contains("not a valid dictionary file") == true)
        #expect(
            pipeline.problems.first?.description.hasPrefix("dictionary/broken.yaml: ") == true)
    }

    @Test("a faulty dictionary file and a faulty rule file are each named with their folder")
    func bothKinds() throws {
        let own = try OwnFolders()
        try own.write("machines: 3\n", to: "dictionary/mine.yaml")
        try own.write("rules: 3\n", to: "rules/mine.yaml")
        try own.write("machines: 3\n", to: "dictionary/projects/mine.yaml")
        let problems = try own.pipeline().problems
        #expect(problems.map(\.kind) == [.dictionary, .dictionary, .rules])
        #expect(problems.map(\.file) == ["mine.yaml", "projects/mine.yaml", "mine.yaml"])
        #expect(Set(problems.map(\.description)).count == 3)
    }

    @Test("a folder that is not there is not a problem")
    func noFolder() throws {
        let nowhere = FileManager.default.temporaryDirectory
            .appendingPathComponent("sayingtype-none-\(UUID().uuidString)")
        let pipeline = try Pipeline.load(
            mode: .correct, profile: "writing", dictionaries: ["books"],
            dictionaryDirectory: shippedDictionary, ruleDirectory: shippedRules,
            userDictionaryDirectory: nowhere, userRuleDirectory: nowhere)
        #expect(pipeline.problems.isEmpty)
        #expect(DictionaryLoader.loadPersonal(in: nowhere).dictionary.entries.isEmpty)
    }

    @Test("a key that is not an entry's stops the file, and the entry and the key are named")
    func anUnknownKey() throws {
        // Loaded without a word before, and the entry had no condition at all.
        let yaml = """
            machines:
              - canonical: "三號機"
                aliases: ["三號雞"]
              - canonical: "四號機"
                aliases: ["四號雞"]
                not_preceded_by: ["第"]
            """
        #expect {
            try DictionaryLoader.load(yaml: yaml, from: anywhere)
        } throws: { error in
            guard
                case DictionaryLoader.LoadError.unknownKey(
                    _, let category, let index, let canonical, let key, let meant) = error
            else { return false }
            return category == "machines" && index == 1 && canonical == "四號機"
                && key == "not_preceded_by" && meant == "notPrecededBy"
        }

        let own = try OwnFolders()
        try own.write(yaml, to: "dictionary/machines.yaml")
        let pipeline = try own.pipeline()
        // The whole file, so that no entry of it is used with half of what it says.
        #expect(try pipeline.run("三號雞").rendered == "三號雞")
        let detail = try #require(pipeline.problems.first?.detail)
        #expect(detail.contains("entry 2 under \"machines\" (四號機)"))
        #expect(detail.contains("\"not_preceded_by\""))
        #expect(detail.contains("did you mean \"notPrecededBy\"?"))
    }

    @Test(
        "the key that was meant is offered when one is near, and not otherwise",
        arguments: [
            ("not_preceded_by", "notPrecededBy"), ("notfollowedby", "notFollowedBy"),
            ("not-followed-by", "notFollowedBy"), ("notPreceededBy", "notPrecededBy"),
            ("alias", "aliases"), ("Aliases", "aliases"), ("canonicl", "canonical"),
            ("extend", "extends"), ("notes", "note"),
            // Nothing is near enough to say.
            ("name", nil), ("category", nil), ("priority", nil), ("colour", nil),
        ] as [(String, String?)])
    func nearestKey(written: String, meant: String?) {
        #expect(DictionaryLoader.nearestKey(to: written) == meant)
    }

    @Test("a match that is neither exact nor phonetic stops the file")
    func anUnknownMatch() throws {
        let yaml = """
            machines:
              - canonical: "三號機"
                aliases: ["三號雞"]
                match: phonetics
            """
        #expect {
            try DictionaryLoader.load(yaml: yaml, from: anywhere)
        } throws: { error in
            guard
                case DictionaryLoader.LoadError.unknownMatch(_, _, let index, _, let value) = error
            else { return false }
            return index == 0 && value == "phonetics"
        }
        for policy in ["exact", "phonetic"] {
            let good = yaml.replacingOccurrences(of: "phonetics", with: policy)
            let entries = try DictionaryLoader.load(yaml: good, from: anywhere).entries
            #expect(entries.map(\.match.rawValue) == [policy])
        }
    }

    @Test("every key an entry has is still read")
    func everyKnownKey() throws {
        let yaml = """
            machines:
              - canonical: "三號機"
                aliases: ["三號雞"]
                match: phonetic
                notFollowedBy: ["肉"]
                notPrecededBy: ["第"]
                note: "the third one"
              - canonical: "三號機"
                aliases: ["山號機"]
                extends: true
            """
        let entry = try #require(
            try DictionaryLoader.load(yaml: yaml, from: anywhere).entries.first)
        #expect(entry.aliases == ["三號雞", "山號機"])
        #expect(entry.match == .phonetic)
        #expect(entry.notFollowedBy == ["肉"])
        #expect(entry.notPrecededBy == ["第"])
        #expect(entry.note == "the third one")
    }

    @Test("the shipped dictionaries have no such fault")
    func shippedFilesAreClean() throws {
        #expect(DictionaryLoader.loadPersonal(in: shippedDictionary).problems.isEmpty)
        #expect(!(try DictionaryLoader.loadDirectory(shippedDictionary)).entries.isEmpty)
    }
}

@Suite("Knowing that a person's own files have changed")
struct PersonalFilesStampTests {

    /// Moves a file's date on, as saving it a moment later would, whatever the clock's grain.
    private func touch(_ url: URL, by seconds: TimeInterval = 5) throws {
        let now = try #require(
            try url.resourceValues(forKeys: [.contentModificationDateKey])
                .contentModificationDate)
        try FileManager.default.setAttributes(
            [.modificationDate: now.addingTimeInterval(seconds)], ofItemAtPath: url.path)
    }

    @Test("files nobody has touched look the same")
    func unchanged() throws {
        let own = try OwnFolders()
        try own.write(machines, to: "dictionary/machines.yaml")
        try own.write("rules: []\n", to: "rules/mine.yaml")
        #expect(own.stamp == own.stamp)
    }

    @Test("a file edited, added or removed is seen, in either folder")
    func changes() throws {
        let own = try OwnFolders()
        try own.write(machines, to: "dictionary/machines.yaml")
        try own.write("rules: []\n", to: "rules/mine.yaml")
        let before = own.stamp

        // Longer, with whatever date the write gave it.
        try own.write(machines + "\n", to: "dictionary/machines.yaml")
        let edited = own.stamp
        #expect(edited != before)

        // The same length, saved later.
        try touch(own.rules.appendingPathComponent("mine.yaml"))
        let touched = own.stamp
        #expect(touched != edited)

        try own.write("rules: []\n", to: "rules/second.yaml")
        let added = own.stamp
        #expect(added != touched)

        try own.write(machines, to: "dictionary/projects/job.yaml")
        let inProjects = own.stamp
        #expect(inProjects != added)

        try FileManager.default.removeItem(at: own.rules.appendingPathComponent("second.yaml"))
        #expect(own.stamp != inProjects)
    }

    @Test("a file that is not read does not count")
    func whatIsNotRead() throws {
        let own = try OwnFolders()
        try own.write(machines, to: "dictionary/machines.yaml")
        let before = own.stamp
        try own.write("notes to self\n", to: "dictionary/README.txt")
        try own.write("rules: []\n", to: "rules/.hidden.yaml")
        try own.write("rules: []\n", to: "rules/mine.yaml.bak")
        #expect(own.stamp == before)
    }

    @Test("no folders, and folders that are not there, look the same as each other")
    func nothingThere() {
        let nowhere = FileManager.default.temporaryDirectory
            .appendingPathComponent("sayingtype-none-\(UUID().uuidString)")
        #expect(
            PersonalFilesStamp(dictionary: nil, rules: nil)
                == PersonalFilesStamp(dictionary: nowhere, rules: nowhere))
    }

    @Test("what was edited is in force once the files are read again")
    func readAgain() throws {
        let own = try OwnFolders()
        try own.write(machines, to: "dictionary/machines.yaml")
        let stamp = own.stamp
        let first = try own.pipeline()
        #expect(try first.run("明天在見，三號雞").rendered == "明天在見，三號機")

        try own.write(
            """
            rules:
              - id: personal.see-you-tomorrow
                match: { regex: "(明天)在(見)" }
                replace: "$1再$2"
            """, to: "rules/mine.yaml")
        // This is the whole of what the app does: it looks, sees a difference, and loads.
        #expect(own.stamp != stamp)
        #expect(try own.pipeline().run("明天在見，三號雞").rendered == "明天再見，三號機")
    }
}
