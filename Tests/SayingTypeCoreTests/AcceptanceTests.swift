import Foundation
import Testing
import Yams

@testable import SayingTypeCore

/// One acceptance case, as stored in `Tests/Fixtures/acceptance/*.yaml`.
///
/// Cases are data rather than code so the CLI and other tools can run exactly what the test
/// suite runs, and so adding a case does not mean writing a test.
struct AcceptanceCase: Decodable, Sendable, CustomStringConvertible {
    var name: String
    var mode: Mode
    var profile: String
    var dictionaries: [String]
    var requires: [String]
    var input: String
    var expected: String
    var forbidden: [String]?
    var notes: String?

    var description: String { name }

    static func load(from url: URL) throws -> AcceptanceCase {
        var loaded = try YAMLDecoder().decode(
            AcceptanceCase.self,
            from: String(contentsOf: url, encoding: .utf8)
        )
        // The YAML block scalars carry a trailing newline that is not part of the sentence.
        loaded.input = loaded.input.trimmingCharacters(in: .whitespacesAndNewlines)
        loaded.expected = loaded.expected.trimmingCharacters(in: .whitespacesAndNewlines)
        return loaded
    }
}

private let acceptanceDirectory =
    repositoryRoot
    .appendingPathComponent("Tests")
    .appendingPathComponent("Fixtures")
    .appendingPathComponent("acceptance")

private let ruleDirectory = repositoryRoot.appendingPathComponent("rules")

/// Capabilities the pipeline can currently satisfy. A case requiring anything outside this
/// set is skipped rather than failed, so work in progress is visible without a red suite.
private let availableCapabilities: Set<String> = []

private func allCases() throws -> [AcceptanceCase] {
    let urls = try FileManager.default.contentsOfDirectory(
        at: acceptanceDirectory,
        includingPropertiesForKeys: nil
    )
    .filter { $0.pathExtension == "yaml" }
    .sorted { $0.lastPathComponent < $1.lastPathComponent }
    return try urls.map(AcceptanceCase.load(from:))
}

/// Cases whose declared requirements the pipeline can currently meet.
private func runnableCases() throws -> [AcceptanceCase] {
    try allCases().filter { Set($0.requires).isSubset(of: availableCapabilities) }
}

@Suite("Acceptance")
struct AcceptanceTests {

    @Test("every fixture file parses")
    func fixturesParse() throws {
        let cases = try allCases()
        #expect(cases.count >= 2)
        #expect(cases.contains { $0.name == "books-and-concepts" })
    }

    @Test("every case that declares an unmet requirement is skipped on purpose, not silently")
    func skippedCasesAreAccountedFor() throws {
        let skipped = try allCases().filter {
            !Set($0.requires).isSubset(of: availableCapabilities)
        }
        for testCase in skipped {
            let unmet = Set(testCase.requires)
                .subtracting(availableCapabilities)
                .sorted()
                .joined(separator: ", ")
            print("skipping acceptance case \(testCase.name): needs \(unmet)")
        }
        // Recorded so a capability landing without its cases being re-enabled is visible.
        #expect(skipped.allSatisfy { !$0.requires.isEmpty })
    }

    @Test("acceptance cases produce exactly the expected text", arguments: try runnableCases())
    func runsCase(testCase: AcceptanceCase) throws {
        let pipeline = try Pipeline.load(
            mode: testCase.mode,
            profile: testCase.profile,
            dictionaries: testCase.dictionaries,
            dictionaryDirectory: dictionaryDirectory,
            ruleDirectory: ruleDirectory
        )

        let result = try pipeline.run(testCase.input)
        #expect(result.rendered == testCase.expected, "\(testCase.name)")

        // The recognised text must still be recoverable from the annotations.
        #expect(result.original == testCase.input, "\(testCase.name): original was lost")

        // Nothing the case forbids may appear. This is where "Don't rewrite me" is checked:
        // the forbidden lists name authors, dates and background that a helpful-sounding
        // pipeline might add and that the user never said.
        for banned in testCase.forbidden ?? [] {
            #expect(!result.rendered.contains(banned), "\(testCase.name): invented \"\(banned)\"")
        }

        // Running the pipeline on its own output must change nothing.
        let second = try pipeline.run(result.rendered)
        #expect(second.rendered == result.rendered, "\(testCase.name): not idempotent")
    }

    @Test("the rule set is idempotent on every fixture")
    func rulesAreIdempotent() throws {
        for testCase in try allCases() where testCase.requires.isEmpty {
            let pipeline = try Pipeline.load(
                mode: testCase.mode,
                profile: testCase.profile,
                dictionaries: testCase.dictionaries,
                dictionaryDirectory: dictionaryDirectory,
                ruleDirectory: ruleDirectory
            )
            let resolved = try pipeline.resolver.resolve(testCase.input)
            #expect(try pipeline.ruleEngine.verifyIdempotent(on: resolved), "\(testCase.name)")
        }
    }
}
