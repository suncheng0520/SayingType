import Foundation

/// Simplified phrases, and the Traditional each is written as.
///
/// A Simplified character can stand for several Traditional ones, and only the word around
/// it says which: 复 is 複 in 重复 and 復 in 恢复, 干 is 幹 in 干嘛 and 乾 in 干净. The
/// system's conversion knows about a thousand such words. This is the table of forty-nine
/// thousand that OpenCC keeps, used as it is published and unmodified; see
/// `THIRD-PARTY-NOTICES.md`. The table is theirs and the code that reads it is not: nothing
/// of OpenCC's program is here.
///
/// It is consulted only for text taken to be Simplified, and what it offers is an offer
/// like the system's: `ConversionGuards` can still refuse it, and has to, because the
/// table also writes 瞭解, 公佈 and 臺北.
///
/// Phrases are found the way OpenCC finds them, the longest first from the left, with no
/// knowledge of where words end. So 三天后 is right only because the table lists it beside
/// 天后.
public struct PhraseTable: Sendable {

    /// Each Simplified phrase, with the Traditional it is written as. The same length.
    private let phrases: [String: String]
    /// The phrases the table gives more than one spelling for: 天后, and 天後.
    private let severalSpellings: Set<String>
    /// The characters that are not written the same in every phrase they are in: 里, 发, 后.
    private let spelledSeveralWays: Set<Character>
    /// The lengths of the phrases that begin with a character, longest first.
    private let lengths: [Character: [Int]]
    /// A character of OpenCC's own standard, with the one Taiwan writes: 裏 and 裡.
    private let variants: [Character: Character]

    public var count: Int { phrases.count }

    /// - Parameters:
    ///   - phrases: lines of a phrase, a tab, and its spellings with spaces between them,
    ///     of which the first is the usual one. Lines beginning with `#` are comments.
    ///   - variants: the same, for single characters.
    public init(phrases text: String, variants variantText: String) {
        var variants: [Character: Character] = [:]
        for (key, value, _) in Self.entries(of: variantText)
        where key.count == 1 && value.count == 1 {
            if let from = key.first, let to = value.first, from != to { variants[from] = to }
        }
        self.init(entries: Self.entries(of: text), variants: variants)
    }

    /// A table written in the program.
    init(_ phrases: KeyValuePairs<String, String>) {
        self.init(entries: phrases.map { ($0.key, $0.value, false) }, variants: [:])
    }

    private init(entries: [Entry], variants: [Character: Character]) {
        var phrases: [String: String] = [:]
        var severalSpellings: Set<String> = []
        var spellings: [Character: Character] = [:]
        var spelledSeveralWays: Set<Character> = []
        var lengths: [Character: Set<Int>] = [:]
        for (key, value, hasOthers) in entries {
            let length = key.count
            // A phrase of one character is the system's business, and one whose spelling
            // is a different length cannot be laid over the text it replaces. The
            // published table has neither.
            guard length > 1, value.count == length, let first = key.first else { continue }
            phrases[key] = value
            if hasOthers { severalSpellings.insert(key) }
            for (from, to) in zip(key, value)
            where spellings.updateValue(to, forKey: from) ?? to != to {
                spelledSeveralWays.insert(from)
            }
            lengths[first, default: []].insert(length)
        }
        self.phrases = phrases
        self.severalSpellings = severalSpellings
        self.spelledSeveralWays = spelledSeveralWays
        self.lengths = lengths.mapValues { $0.sorted(by: >) }
        self.variants = variants
    }

    /// Reads `STPhrases.txt` and `TWVariants.txt` from a folder.
    public init(directory: URL) throws {
        self.init(
            phrases: try String(
                contentsOf: directory.appendingPathComponent(Self.phrasesFile), encoding: .utf8),
            variants: try String(
                contentsOf: directory.appendingPathComponent(Self.variantsFile), encoding: .utf8))
    }

    public static let phrasesFile = "STPhrases.txt"
    public static let variantsFile = "TWVariants.txt"

    private typealias Entry = (key: String, value: String, hasOthers: Bool)

    private static func entries(of text: String) -> [Entry] {
        text.split(whereSeparator: \.isNewline).compactMap { line in
            guard !line.hasPrefix("#"), let tab = line.firstIndex(of: "\t") else { return nil }
            let spellings = line[line.index(after: tab)...].split(separator: " ")
            guard let usual = spellings.first else { return nil }
            return (String(line[..<tab]), String(usual), spellings.count > 1)
        }
    }

    /// A phrase found in a text, and how the table writes it.
    struct Match {
        /// Where the phrase begins.
        let start: Int
        /// As long as the phrase. A character the table leaves as it is, is here too.
        let written: [Character]
        /// Whether the table has another spelling for it as well.
        let hasOtherSpellings: Bool
    }

    /// The phrases of the table found in `source`, the longest first from the left.
    ///
    /// - Parameters:
    ///   - isEligible: whether the character at a position may be part of a phrase. A
    ///     phrase is matched only where every character of it is.
    ///   - isAccepted: whether a phrase found may be taken, by where it begins and how
    ///     long it is. A shorter one from the same place is tried when it may not.
    func matches(
        in source: [Character], where isEligible: (Int) -> Bool,
        accepting isAccepted: (_ start: Int, _ length: Int) -> Bool = { _, _ in true }
    ) -> [Match] {
        var found: [Match] = []
        var index = 0
        while index < source.count {
            guard
                let length = longestPhrase(
                    in: source, at: index, where: isEligible, accepting: isAccepted),
                case let phrase = String(source[index..<(index + length)]),
                let written = phrases[phrase]
            else {
                index += 1
                continue
            }
            found.append(
                Match(
                    start: index, written: written.map { variants[$0] ?? $0 },
                    hasOtherSpellings: severalSpellings.contains(phrase)))
            index += length
        }
        return found
    }

    /// Whether it takes a phrase to say how this character is written. For most it does not.
    func hasSeveralSpellings(_ character: Character) -> Bool {
        spelledSeveralWays.contains(character)
    }

    /// What one phrase of the table says about one character.
    struct Reading {
        let start: Int
        let length: Int
        /// The character as this phrase writes it.
        let written: Character
    }

    /// Every phrase of the table lying over `index`, and what it writes there.
    ///
    /// The match takes the longest phrase from the left and never looks back, so 他钟爱 is
    /// read as 他钟 and 爱, when 钟爱 was there to be found. These are all that were there.
    func readings(
        at index: Int, in source: [Character], where isEligible: (Int) -> Bool
    ) -> [Reading] {
        var found: [Reading] = []
        for start in stride(from: index, through: max(0, index - Self.longestKnown + 1), by: -1) {
            guard let lengths = lengths[source[start]] else { continue }
            for length in lengths where start + length > index && start + length <= source.count {
                guard let written = phrases[String(source[start..<(start + length)])],
                    (start..<(start + length)).allSatisfy(isEligible)
                else { continue }
                let there = Array(written)[index - start]
                found.append(
                    Reading(start: start, length: length, written: variants[there] ?? there))
            }
        }
        return found
    }

    /// No phrase in the published table is longer.
    private static let longestKnown = 12

    private func longestPhrase(
        in source: [Character], at index: Int, where isEligible: (Int) -> Bool,
        accepting isAccepted: (_ start: Int, _ length: Int) -> Bool
    ) -> Int? {
        guard isEligible(index), let lengths = lengths[source[index]] else { return nil }
        return lengths.first { length in
            index + length <= source.count
                && phrases[String(source[index..<(index + length)])] != nil
                && ((index + 1)..<(index + length)).allSatisfy(isEligible)
                && isAccepted(index, length)
        }
    }
}

// MARK: - The table that ships

extension PhraseTable {

    /// The table that comes with the package, or nil where its files cannot be found.
    ///
    /// Nil is not a failure to stop for: conversion then goes by the system's rules alone,
    /// as it did before there was a table. The tests insist that it is found, and
    /// `Scripts/make-app.sh` that it is in the app.
    public static let shipped: PhraseTable? = {
        guard let folder = shippedFolder else { return nil }
        return try? PhraseTable(directory: folder)
    }()

    /// The folder of OpenCC's files inside this module's resource bundle.
    ///
    /// SwiftPM generates an accessor for that bundle, and it is not used, because it stops
    /// the program when the bundle is not where it looked. The places are the same ones:
    /// an app's resources, beside a command-line tool, and beside or inside a test bundle.
    public static let shippedFolder: URL? = {
        let here = Bundle(for: Anchor.self)
        let places = [
            Bundle.main.resourceURL,
            here.resourceURL,
            Bundle.main.bundleURL,
            here.bundleURL.deletingLastPathComponent(),
        ]
        for place in places {
            guard let url = place?.appendingPathComponent(bundleName),
                let bundle = Bundle(url: url),
                let folder = bundle.url(forResource: folderName, withExtension: nil),
                FileManager.default.fileExists(
                    atPath: folder.appendingPathComponent(phrasesFile).path)
            else { continue }
            return folder
        }
        return nil
    }()

    /// What SwiftPM calls the bundle: the package, an underscore, the target.
    public static let bundleName = "SayingType_SayingTypeCore.bundle"
    static let folderName = "opencc"

    /// Only here to ask which bundle this code was linked into.
    private final class Anchor {}
}
