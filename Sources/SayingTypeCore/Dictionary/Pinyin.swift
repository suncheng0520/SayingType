import Foundation

/// One Mandarin syllable, split the way Chinese phonology splits it.
public struct Syllable: Sendable, Hashable {
    /// The consonant onset. Empty for a syllable that begins with its vowel.
    public var initial: String
    /// Everything after the onset.
    public var final: String
    /// 1 to 4, or 5 for the neutral tone.
    public var tone: Int

    public init(initial: String, final: String, tone: Int) {
        self.initial = initial
        self.final = final
        self.tone = tone
    }

    public var description: String { "\(initial)\(final)\(tone)" }
}

/// Turns Chinese text into syllables, using ICU's transliteration.
///
/// No pinyin table is bundled. `CFStringTransform` with `kCFStringTransformMandarinLatin`
/// ships with the system and produces space-separated toned pinyin, and tones arrive as
/// combining diacritics that NFD decomposition recovers.
///
/// It is not correct pinyin. The transform is character-wise with one default reading per
/// character, so it returns `yīn lè` for 音樂 and `zhòng fù` for 重複. That does not matter
/// here, because both sides of every comparison pass through the same transform, which makes
/// it a consistent phonetic hash rather than a pronunciation. It would matter, and this type
/// must not be used, for anything shown to a user as pinyin.
public enum Pinyin {

    /// Ordered longest first so that `zh`, `ch` and `sh` win over `z`, `c` and `s`.
    static let initials = [
        "zh", "ch", "sh",
        "b", "p", "m", "f", "d", "t", "n", "l", "g", "k", "h",
        "j", "q", "x", "r", "z", "c", "s", "y", "w",
    ]

    /// Reads a syllable's tone from its combining diacritic and returns the bare letters.
    static func toneAndBase(_ syllable: String) -> (base: String, tone: Int) {
        var tone = 5
        var base = ""
        for scalar in syllable.decomposedStringWithCanonicalMapping.unicodeScalars {
            switch scalar.value {
            case 0x0304: tone = 1  // macron
            case 0x0301: tone = 2  // acute
            case 0x030C: tone = 3  // caron
            case 0x0300: tone = 4  // grave
            default: base.unicodeScalars.append(scalar)
            }
        }
        return (base.precomposedStringWithCanonicalMapping.lowercased(), tone)
    }

    static func split(_ base: String) -> (initial: String, final: String) {
        for candidate in initials where base.hasPrefix(candidate) {
            return (candidate, String(base.dropFirst(candidate.count)))
        }
        return ("", base)
    }

    /// The syllables of a string. Latin runs come back unchanged as zero-initial syllables,
    /// which is what lets a Chinese transcription be compared against a Latin canonical form.
    public static func syllables(of text: String) -> [Syllable] {
        guard !text.isEmpty else { return [] }
        let mutable = NSMutableString(string: text) as CFMutableString
        CFStringTransform(mutable, nil, kCFStringTransformMandarinLatin, false)
        return (mutable as String)
            .split(separator: " ")
            .map { part in
                let (base, tone) = toneAndBase(String(part))
                let (initial, final) = split(base)
                return Syllable(initial: initial, final: final, tone: tone)
            }
    }

    /// A tone-insensitive key for bucketing candidates before the expensive comparison.
    public static func coarseKey(of text: String) -> String {
        syllables(of: text).map { "\($0.initial)\($0.final)" }.joined(separator: "-")
    }
}
