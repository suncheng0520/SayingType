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
        var phrases: [String: String] = [:]
        var lengths: [Character: Set<Int>] = [:]
        for (key, value) in Self.entries(of: text) {
            let length = key.count
            // A phrase of one character is the system's business, and one whose spelling
            // is a different length cannot be laid over the text it replaces. The
            // published table has neither.
            guard length > 1, value.count == length, let first = key.first else { continue }
            phrases[key] = value
            lengths[first, default: []].insert(length)
        }
        self.phrases = phrases
        self.lengths = lengths.mapValues { $0.sorted(by: >) }

        var variants: [Character: Character] = [:]
        for (key, value) in Self.entries(of: variantText) where key.count == 1 && value.count == 1 {
            if let from = key.first, let to = value.first, from != to { variants[from] = to }
        }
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

    private static func entries(of text: String) -> [(key: String, value: String)] {
        text.split(whereSeparator: \.isNewline).compactMap { line in
            guard !line.hasPrefix("#"), let tab = line.firstIndex(of: "\t") else { return nil }
            let spellings = line[line.index(after: tab)...].split(separator: " ")
            guard let usual = spellings.first else { return nil }
            return (String(line[..<tab]), String(usual))
        }
    }

    /// A phrase found in a text, and how the table writes it.
    struct Match {
        /// Where the phrase begins.
        let start: Int
        /// As long as the phrase. A character the table leaves as it is, is here too.
        let written: [Character]
    }

    /// The phrases of the table found in `source`, the longest first from the left.
    ///
    /// - Parameter isEligible: whether the character at a position may be part of a
    ///   phrase. A phrase is matched only where every character of it is.
    func matches(in source: [Character], where isEligible: (Int) -> Bool) -> [Match] {
        var found: [Match] = []
        var index = 0
        while index < source.count {
            guard let length = longestPhrase(in: source, at: index, where: isEligible),
                let written = phrases[String(source[index..<(index + length)])]
            else {
                index += 1
                continue
            }
            found.append(Match(start: index, written: written.map { variants[$0] ?? $0 }))
            index += length
        }
        return found
    }

    /// Whether some phrase of the table lying over `index` writes `character` there.
    ///
    /// Not the phrase that was matched, necessarily. The match takes the longest phrase
    /// from the left and never looks back, so 他钟爱 is read as 他钟 and 爱, when 钟爱 was
    /// there to be found.
    func hasPhrase(
        writing character: Character, at index: Int, in source: [Character],
        where isEligible: (Int) -> Bool
    ) -> Bool {
        for start in stride(from: index, through: max(0, index - Self.longestKnown + 1), by: -1) {
            guard let lengths = lengths[source[start]] else { continue }
            for length in lengths where start + length > index && start + length <= source.count {
                guard let written = phrases[String(source[start..<(start + length)])],
                    (start..<(start + length)).allSatisfy(isEligible)
                else { continue }
                let there = Array(written)[index - start]
                if (variants[there] ?? there) == character { return true }
            }
        }
        return false
    }

    /// No phrase in the published table is longer.
    private static let longestKnown = 12

    private func longestPhrase(
        in source: [Character], at index: Int, where isEligible: (Int) -> Bool
    ) -> Int? {
        guard isEligible(index), let lengths = lengths[source[index]] else { return nil }
        return lengths.first { length in
            index + length <= source.count
                && phrases[String(source[index..<(index + length)])] != nil
                && ((index + 1)..<(index + length)).allSatisfy(isEligible)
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
