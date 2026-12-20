import ArgumentParser
import Foundation
import SayingTypeCore

/// Creates a directory only its owner can read.
///
/// Everything under `UserLocations.root` is personal: names of people, and recordings of a
/// voice. The default mode for a new directory lets every account on the machine read it.
func createPrivateDirectory(_ url: URL) throws {
    try FileManager.default.createDirectory(
        at: url, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
    try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: url.path)
}

struct ImportVocabulary: ParsableCommand {
    static let configuration = CommandConfiguration(
        commandName: "import-vocabulary",
        abstract: "Turn a list of terms and a list of corrections into your own dictionary.",
        discussion: """
            For vocabulary collected before SayingType: a YAML file of terms grouped under \
            headings, and optionally a YAML file whose `simple_replacements` list records \
            what recognition wrote (`from`) and what was meant (`to`). Each term becomes a \
            dictionary entry and each correction becomes an alias of the term it corrects to.

            The same file's `context_replacements` list, of corrections that hold only in \
            some company (`pattern`, a regular expression, and `replace`), becomes a file \
            of your own rules.

            Both are written to your own directories, outside the repository, and are \
            loaded after what ships. Run it again whenever the source files change; it \
            replaces only the files it wrote.
            """
    )

    @Option(name: .long, help: "YAML file of terms: headings, each with a list of terms.")
    var terms: String

    @Option(name: .long, help: "YAML file with a simple_replacements list of from/to pairs.")
    var corrections: String?

    @Option(name: .long, help: "Names the output file: imported-<name>.yaml.")
    var name = "vocabulary"

    @Option(name: .long, help: "Where to write. Defaults to your own dictionary directory.")
    var output: String?

    @Option(
        name: .long,
        help: """
            Where to write the rules. Defaults to your own rules directory, and to nowhere \
            when --output is given.
            """
    )
    var rulesOutput: String?

    @Flag(name: .long, help: "Report what would be written without writing it.")
    var dryRun = false

    func run() throws {
        let termsURL = URL(fileURLWithPath: terms)
        let parsedTerms = try VocabularyImporter.parseTerms(
            yaml: try String(contentsOf: termsURL, encoding: .utf8))

        var parsedCorrections: [VocabularyImporter.Correction] = []
        var contextRules: [VocabularyImporter.ContextRule] = []
        var sources = [termsURL.path]
        var correctionsSource: String?
        if let corrections {
            let url = URL(fileURLWithPath: corrections)
            let parsed = try VocabularyImporter.parseCorrections(
                yaml: try String(contentsOf: url, encoding: .utf8))
            parsedCorrections = parsed.corrections
            contextRules = parsed.contextRules
            sources.append(url.path)
            correctionsSource = url.path
        }

        let outcome = VocabularyImporter.convert(terms: parsedTerms, corrections: parsedCorrections)

        let directory =
            output.map { URL(fileURLWithPath: $0) } ?? UserLocations.dictionaryDirectory
        let destination = directory.appendingPathComponent("imported-\(name).yaml")

        let byCategory = Dictionary(grouping: outcome.entries, by: \.category)
        print("\(outcome.entries.count) terms, \(outcome.aliasCount) corrections:")
        for category in byCategory.keys.sorted() {
            let entries = byCategory[category] ?? []
            let aliases = entries.reduce(0) { $0 + $1.aliases.count }
            print("  \(category): \(entries.count) terms, \(aliases) corrections")
        }
        if !outcome.skipped.isEmpty {
            print("\nnot imported:")
            for skipped in outcome.skipped {
                print("  \(skipped.item): \(skipped.reason)")
            }
        }
        // A dictionary folder somebody named is somewhere of their own choosing, and
        // rules written to the usual place beside it would take effect in the app.
        let rulesDirectory =
            rulesOutput.map { URL(fileURLWithPath: $0) }
            ?? (output == nil ? UserLocations.rulesDirectory : nil)
        let rulesDestination = rulesDirectory?.appendingPathComponent("imported-\(name).yaml")
        let converted = VocabularyImporter.convert(contextRules: contextRules, name: name)
        if !contextRules.isEmpty {
            print("\n\(converted.rules.count) context-bound rules:")
            for rule in converted.rules {
                print("  \(rule.id)  \(rule.description)")
            }
            if !converted.skipped.isEmpty {
                print("\nnot imported:")
                for skipped in converted.skipped {
                    print("  \(skipped.item): \(skipped.reason)")
                }
            }
            if rulesDestination == nil {
                print("\nthe rules are not written: name a folder with --rules-output")
            }
        }

        guard !dryRun else {
            print("\ndry run: nothing written. Would write \(destination.path)")
            if let rulesDestination, !contextRules.isEmpty {
                print("and \(rulesDestination.path)")
            }
            return
        }

        let header =
            [
                "Generated by `sayingtype import-vocabulary` from:"
            ] + sources.map { "  \($0)" } + [
                "",
                "Do not edit this file: the next import replaces it. Put your own entries in",
                "another file in this folder. Files load in name order and a later one wins,",
                "so name it to sort after this one, for example my-terms.yaml.",
                "",
                "Every alias here is a misrecognition that was seen in real dictation and",
                "corrected by hand.",
            ]
        if output == nil {
            try createPrivateDirectory(UserLocations.root)
            try createPrivateDirectory(directory)
        } else {
            // A folder the person named is theirs to set permissions on.
            try FileManager.default.createDirectory(
                at: directory, withIntermediateDirectories: true)
        }
        try VocabularyImporter.render(outcome.entries, header: header)
            .write(to: destination, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes(
            [.posixPermissions: 0o600], ofItemAtPath: destination.path)
        print("\nwrote \(destination.path)")

        // Written even when nothing converted, so that rules taken out of the source
        // stop applying. Not written when the source never had any: there is no file of
        // this command's to replace, and no reason to make a folder.
        guard let rulesDirectory, let rulesDestination, let correctionsSource,
            !contextRules.isEmpty || FileManager.default.fileExists(atPath: rulesDestination.path)
        else { return }
        let rulesHeader = [
            "Generated by `sayingtype import-vocabulary` from:",
            "  \(correctionsSource)",
            "",
            "Do not edit this file: the next import replaces it. Put your own rules in",
            "another file in this folder, for example my-rules.yaml. Files load in name",
            "order, after the shipped rules, whatever the profile. A later file can switch",
            "a rule here off by listing its id under `disable:`.",
            "",
            "Each rule corrects a word only in the company its pattern names.",
        ]
        if rulesOutput == nil {
            try createPrivateDirectory(UserLocations.root)
            try createPrivateDirectory(rulesDirectory)
        } else {
            try FileManager.default.createDirectory(
                at: rulesDirectory, withIntermediateDirectories: true)
        }
        try VocabularyImporter.render(converted.rules, header: rulesHeader)
            .write(to: rulesDestination, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes(
            [.posixPermissions: 0o600], ofItemAtPath: rulesDestination.path)
        print("wrote \(rulesDestination.path)")
    }
}
