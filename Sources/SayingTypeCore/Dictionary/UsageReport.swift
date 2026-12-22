import Foundation

/// What a person's kept sentences say about how they speak, for proposing what to add to
/// their dictionary: the words they use most, the words that sound alike and are written
/// otherwise, and what the dictionary and the rules change most.
///
/// **It proposes and decides nothing.** Mandarin is dense in homophones, and which of
/// 程式 and 城市 was meant is in the words round it, which a person reads at a glance and
/// this cannot. So every candidate comes with its count and a few pieces of the sentences
/// it was in, and a person says which are right. Nothing here writes a file.
///
/// It reads what was typed, which is after the dictionary: what the dictionary already
/// puts right is not there to be found, and what is left is what it does not know yet.
public struct UsageReport: Sendable, Equatable {

    public struct Tally: Sendable, Equatable {
        public var text: String
        public var count: Int
    }

    /// One way of writing something, how often, and where.
    public struct Spelling: Sendable, Equatable {
        public var text: String
        public var count: Int
        /// Short pieces of the sentences it is in, the newest first, with it in 【】.
        public var examples: [String]
    }

    /// Words that sound the same and are written more than one way.
    public struct SoundAlike: Sendable, Equatable {
        /// The most used first.
        public var spellings: [Spelling]
    }

    /// Something written one way that sounds like something written another.
    public struct NearMiss: Sendable, Equatable {
        public var written: Spelling
        public var soundsLike: String
        /// The category of the dictionary term it sounds like; nil for a word of the
        /// person's own.
        public var category: String?
        /// How often the word it sounds like is used, for a word of the person's own.
        public var targetCount: Int
        public var similarity: Double
        /// Whether the system's segmenter takes what was written for an ordinary word,
        /// which is the commonest way for a sound-alike to be what was meant.
        public var isOrdinaryWord: Bool
    }

    /// One change the dictionary or a rule made, and how often.
    public struct Correction: Sendable, Equatable {
        public var original: String
        public var written: String
        public var layer: Layer
        /// The dictionary category or the rule's identifier.
        public var source: String?
        public var count: Int
    }

    public var sentences = 0
    public var first: Date?
    public var last: Date?
    /// Words of two Han characters or more, as the system's segmenter divides them.
    public var words: [Tally] = []
    /// English words and the like, counted whatever their capitals.
    public var latinWords: [Tally] = []
    /// Runs of two to four words that come back together, which the segmenter does not
    /// take for one word: names and terms the dictionary may want.
    public var runs: [Tally] = []
    public var soundAlikes: [SoundAlike] = []
    /// Runs that sound like a dictionary term and are written otherwise.
    public var nearTerms: [NearMiss] = []
    /// Runs that sound like one of the person's frequent words and are written otherwise.
    public var nearWords: [NearMiss] = []
    public var corrections: [Correction] = []
    /// What was offered and not done, because a guard said no.
    public var suggestions: [Correction] = []
    public var routine: [ChangeSummary.Routine: Int] = [:]
    /// Sentences whose typed text differs from what the engine wrote, with no record of
    /// what was done kept with them.
    public var unexplained = 0

    /// How many of each list, and how often something must come up to be in one.
    public struct Limits: Sendable {
        public var shown: Int
        public var atLeast: Int
        public var examples: Int

        public init(shown: Int = 20, atLeast: Int = 2, examples: Int = 3) {
            self.shown = max(1, shown)
            self.atLeast = max(1, atLeast)
            self.examples = max(1, examples)
        }
    }

    /// - Parameters:
    ///   - kept: the sentences, in any order.
    ///   - dictionary: the dictionary the sentences went through, shipped and the
    ///     person's own, whose terms are listened for.
    public init(
        _ kept: [KeptSentence], dictionary: TermDictionary, limits: Limits = Limits()
    ) {
        let kept = kept.sorted { $0.date < $1.date }
        sentences = kept.count
        first = kept.first?.date
        last = kept.last?.date
        var scan = Scan(limits: limits)
        var changes: [ChangeKey: Int] = [:]
        var offered: [ChangeKey: Int] = [:]
        for (index, sentence) in kept.enumerated() {
            scan.read(sentence.text, as: index)
            if let result = sentence.result {
                let summary = ChangeSummary(result)
                for change in summary.changes { changes[ChangeKey(change), default: 0] += 1 }
                for change in summary.suggestions { offered[ChangeKey(change), default: 0] += 1 }
                for (kind, count) in summary.routine { routine[kind, default: 0] += count }
            } else if sentence.text != sentence.recognised {
                unexplained += 1
            }
        }
        let known = Set(
            dictionary.entries.flatMap(\.matchableForms).map(Self.bare)
                + dictionary.entries.map(\.spokenForm))
        let texts = kept.map(\.text)

        words = Self.top(scan.words, limits)
        latinWords = Self.top(scan.latin.mapValues(\.count), limits, display: scan.latinDisplay)
        runs = Self.top(scan.maximalRuns(atLeast: limits.atLeast, known: known), limits)
        soundAlikes = scan.soundAlikes(texts: texts)

        let listening = Listening(scan: scan, dictionary: dictionary, known: known)
        (nearTerms, nearWords) = listening.nearMisses(texts: texts, limits: limits)
        corrections = Self.sorted(changes, limits)
        suggestions = Self.sorted(offered, limits)
    }

    // MARK: - Changes

    private struct ChangeKey: Hashable {
        var original: String
        var written: String
        var layer: Layer
        var source: String?

        init(_ change: ChangeSummary.Change) {
            original = change.original
            written = change.written
            layer = change.layer
            source = change.source
        }
    }

    private static func sorted(_ counts: [ChangeKey: Int], _ limits: Limits) -> [Correction] {
        counts
            .sorted {
                $0.value != $1.value ? $0.value > $1.value : $0.key.original < $1.key.original
            }
            .prefix(limits.shown)
            .map {
                Correction(
                    original: $0.key.original, written: $0.key.written, layer: $0.key.layer,
                    source: $0.key.source, count: $0.value)
            }
    }

    // MARK: - Counting

    static func top(_ counts: [String: Int], _ limits: Limits, display: [String: String] = [:])
        -> [Tally]
    {
        counts
            .filter { $0.value >= limits.atLeast }
            .sorted { $0.value != $1.value ? $0.value > $1.value : $0.key < $1.key }
            .prefix(limits.shown)
            .map { Tally(text: display[$0.key] ?? $0.key, count: $0.value) }
    }

    /// A dictionary form with the marks that enclose a title or a concept taken off.
    static func bare(_ form: String) -> String {
        String(form.filter { !"《》「」『』〈〉".contains($0) })
    }

    static func isHan(_ character: Character) -> Bool {
        character.unicodeScalars.allSatisfy(\.properties.isIdeographic)
    }

    /// A piece of a sentence round an occurrence, with the occurrence in 【】.
    static func example(_ text: [Character], at start: Int, length: Int, room: Int = 8) -> String {
        let from = max(0, start - room)
        let to = min(text.count, start + length + room)
        let before = String(text[from..<start])
        let found = String(text[start..<(start + length)])
        let after = String(text[(start + length)..<to])
        let piece =
            (from > 0 ? "…" : "") + before + "【" + found + "】" + after
            + (to < text.count ? "…" : "")
        return String(piece.map { $0.isNewline ? " " : $0 })
    }
}

/// Where something was seen: which sentence, and where in it.
private struct Place: Sendable {
    var sentence: Int
    var start: Int
    var length: Int
}

/// The places last seen, as many as are wanted, the newest kept.
private struct Places: Sendable {
    var count = 0
    var newest: [Place] = []

    mutating func add(_ place: Place, keeping: Int) {
        count += 1
        newest.append(place)
        if newest.count > keeping { newest.removeFirst() }
    }
}

/// One pass over the text of every sentence.
private struct Scan {
    let limits: UsageReport.Limits

    var words: [String: Int] = [:]
    var wordPlaces: [String: Places] = [:]
    var latin: [String: Places] = [:]
    var latinSpellings: [String: [String: Int]] = [:]
    var runCounts: [String: Int] = [:]
    /// Where the segmenter's words begin and end in each sentence, as character offsets.
    var boundaries: [Set<Int>] = []

    /// Words of one character that a run does not begin or end on: a run that does is a
    /// phrase round a word, 這座城市 or 說好了, not a name.
    static let edges: Set<Character> = Set(
        "的了是在我你他她它們就也都和跟與很這那有沒不要會說嗎呢吧啊呀喔哦嗯欸還又再才把被讓給對從到為而但或及"
            + "個座隻條張位件種些")

    init(limits: UsageReport.Limits) {
        self.limits = limits
    }

    mutating func read(_ text: String, as sentence: Int) {
        let characters = Array(text)
        // Where each UTF-16 offset falls among the characters, for the segmenter's ranges.
        var offsets: [Int] = []
        offsets.reserveCapacity(text.utf16.count + 1)
        for (index, character) in characters.enumerated() {
            for _ in 0..<character.utf16.count { offsets.append(index) }
        }
        offsets.append(characters.count)

        var hanTokens: [(start: Int, length: Int, text: String)] = []
        var edgesHere = Set<Int>()
        for range in Self.tokens(of: text) {
            let start = offsets[range.location]
            let end = offsets[min(range.location + range.length, offsets.count - 1)]
            guard end > start else { continue }
            edgesHere.insert(start)
            edgesHere.insert(end)
            let token = characters[start..<end]
            if token.allSatisfy(UsageReport.isHan) {
                let word = String(token)
                hanTokens.append((start, end - start, word))
                if token.count >= 2 {
                    words[word, default: 0] += 1
                    wordPlaces[word, default: Places()].add(
                        Place(sentence: sentence, start: start, length: end - start),
                        keeping: limits.examples)
                }
            } else if token.count >= 2, token.allSatisfy({ $0.isLetter || $0.isNumber }),
                token.contains(where: { $0.isASCII && $0.isLetter })
            {
                let word = String(token)
                let key = word.lowercased()
                latin[key, default: Places()].add(
                    Place(sentence: sentence, start: start, length: end - start),
                    keeping: limits.examples)
                latinSpellings[key, default: [:]][word, default: 0] += 1
            }
        }

        boundaries.append(edgesHere)

        // Runs of two to four whole words, side by side with nothing between them.
        for first in hanTokens.indices where !Self.isEdge(hanTokens[first].text) {
            var text = hanTokens[first].text
            var end = hanTokens[first].start + hanTokens[first].length
            for next in (first + 1)..<min(first + 4, hanTokens.count) {
                guard hanTokens[next].start == end else { break }
                text += hanTokens[next].text
                end += hanTokens[next].length
                guard (3...8).contains(text.count), !Self.isEdge(hanTokens[next].text) else {
                    continue
                }
                runCounts[text, default: 0] += 1
            }
        }
    }

    static func isEdge(_ token: String) -> Bool {
        token.count == 1 && token.first.map(edges.contains) == true
    }

    /// The most common spelling of each Latin word.
    var latinDisplay: [String: String] {
        latinSpellings.mapValues { spellings in
            spellings.max { $0.value != $1.value ? $0.value < $1.value : $0.key > $1.key }?.key
                ?? ""
        }
    }

    /// Runs that come up often enough, without those inside a longer one that comes up
    /// nearly as often, and without what the dictionary already knows.
    ///
    /// Longest first, each kept run marks every shorter run inside it with its count, so
    /// that a run is looked up once and not compared with every other.
    func maximalRuns(atLeast: Int, known: Set<String>) -> [String: Int] {
        let frequent = runCounts.filter { $0.value >= atLeast && !known.contains($0.key) }
        var kept: [String: Int] = [:]
        var covered: [String: Int] = [:]
        for (run, count) in frequent.sorted(by: { $0.key.count > $1.key.count }) {
            if let longer = covered[run], longer * 5 >= count * 4 { continue }
            kept[run] = count
            let characters = Array(run)
            for length in 3..<characters.count {
                for start in 0...(characters.count - length) {
                    let inside = String(characters[start..<(start + length)])
                    covered[inside] = max(covered[inside] ?? 0, count)
                }
            }
        }
        return kept
    }

    /// Words that sound the same, tones aside, and are written more than one way.
    func soundAlikes(texts: [String]) -> [UsageReport.SoundAlike] {
        var bySound: [String: [String]] = [:]
        for word in words.keys {
            let syllables = Pinyin.syllables(of: word)
            guard syllables.count == word.count else { continue }
            bySound[
                syllables.map { "\($0.initial)\($0.final)" }.joined(separator: "-"), default: []
            ]
            .append(word)
        }
        let groups = bySound.values
            .filter { $0.count > 1 }
            .map { group in group.sorted { (words[$0] ?? 0, $1) > (words[$1] ?? 0, $0) } }
            .filter { group in group.reduce(0) { $0 + (words[$1] ?? 0) } >= limits.atLeast }
            .sorted { left, right in
                let a = (words[left[1]] ?? 0, words[left[0]] ?? 0, left[0])
                let b = (words[right[1]] ?? 0, words[right[0]] ?? 0, right[0])
                return a.0 != b.0 ? a.0 > b.0 : a.1 != b.1 ? a.1 > b.1 : a.2 < b.2
            }
            .prefix(limits.shown)
        return groups.map { group in
            UsageReport.SoundAlike(
                spellings: group.map { word in
                    spelling(word, count: words[word] ?? 0, places: wordPlaces[word], texts: texts)
                })
        }
    }

    func spelling(_ text: String, count: Int, places: Places?, texts: [String])
        -> UsageReport.Spelling
    {
        UsageReport.Spelling(
            text: text, count: count,
            examples: (places?.newest ?? []).reversed().map { place in
                UsageReport.example(
                    Array(texts[place.sentence]), at: place.start, length: place.length)
            })
    }

    static func tokens(of text: String) -> [CFRange] {
        let string = text as CFString
        guard
            let tokenizer = CFStringTokenizerCreate(
                kCFAllocatorDefault, string,
                CFRange(location: 0, length: CFStringGetLength(string)),
                kCFStringTokenizerUnitWord, Locale(identifier: "zh_TW") as CFLocale)
        else { return [] }
        var ranges: [CFRange] = []
        while CFStringTokenizerAdvanceToNextToken(tokenizer) != [] {
            ranges.append(CFStringTokenizerGetCurrentTokenRange(tokenizer))
        }
        return ranges
    }
}

/// Listens through every sentence for runs that sound like a dictionary term, or like one of
/// the person's frequent words, and are written otherwise.
///
/// Comparing every run of every sentence with every term by `PhoneticMatcher` would take
/// minutes over a year of sentences. So each syllable is first reduced to a class: its
/// onset and its rhyme, each standing for every onset or rhyme it can be confused with,
/// and no tone. A run is compared only with terms whose classes it shares, all of them or
/// all but one; `PhoneticMatcher` then decides as it always does. A run two syllables
/// unlike in class is not looked at: at most it would have scored just over the line.
private struct Listening {

    struct Target {
        var text: String
        var characters: [Character]
        var sound: PhoneticMatcher.Sound
        var codes: [UInt16]
        var category: String?
        var count: Int
    }

    let targets: [Target]
    let index: [UInt64: [Int]]
    let lengths: [Int]
    let known: Set<String>
    let scan: Scan

    /// Two syllables are the fewest a term is listened for with; a term that short only
    /// by a run that sounds exactly like it, tones aside.
    static let shortest = 2
    /// The fewest times a word of the person's own is used before others are compared
    /// with it.
    static let frequent = 5

    init(scan: Scan, dictionary: TermDictionary, known: Set<String>) {
        self.scan = scan
        self.known = known
        var targets: [Target] = []
        var seen = Set<String>()
        for entry in dictionary.entries {
            let form = entry.spokenForm
            guard form.count >= Self.shortest, form.allSatisfy(UsageReport.isHan),
                seen.insert(form).inserted
            else { continue }
            let syllables = Pinyin.syllables(of: form)
            guard syllables.count == form.count else { continue }
            targets.append(
                Target(
                    text: form, characters: Array(form),
                    sound: .init(text: form, syllables: syllables),
                    codes: syllables.map(SoundClass.code), category: entry.category, count: 0))
        }
        let own = scan.words.merging(scan.runCounts) { max($0, $1) }
            .filter { $0.value >= Self.frequent && $0.key.count >= 3 && !known.contains($0.key) }
            .sorted { $0.value != $1.value ? $0.value > $1.value : $0.key < $1.key }
            .prefix(200)
        for (word, count) in own where seen.insert(word).inserted {
            let syllables = Pinyin.syllables(of: word)
            guard syllables.count == word.count else { continue }
            targets.append(
                Target(
                    text: word, characters: Array(word),
                    sound: .init(text: word, syllables: syllables),
                    codes: syllables.map(SoundClass.code), category: nil, count: count))
        }
        var index: [UInt64: [Int]] = [:]
        for (number, target) in targets.enumerated() {
            index[SoundClass.key(target.codes[...], skipping: nil), default: []].append(number)
            guard target.codes.count >= 3 else { continue }
            for position in 0..<min(target.codes.count, SoundClass.packed) {
                index[SoundClass.key(target.codes[...], skipping: position), default: []]
                    .append(number)
            }
        }
        self.targets = targets
        self.index = index
        lengths = Array(Set(targets.map(\.codes.count))).sorted()
    }

    private struct Found {
        var places = Places()
        var similarity = 0.0
    }

    private struct Pair: Hashable {
        var written: String
        var target: Int
    }

    func nearMisses(texts: [String], limits: UsageReport.Limits)
        -> (terms: [UsageReport.NearMiss], words: [UsageReport.NearMiss])
    {
        guard !targets.isEmpty else { return ([], []) }
        let matcher = PhoneticMatcher()
        var found: [String: [Int: Found]] = [:]
        var verdicts: [Pair: Double] = [:]
        var candidates: [Int] = []

        for (sentence, text) in texts.enumerated() {
            let characters = Array(text)
            var start = 0
            while start < characters.count {
                guard UsageReport.isHan(characters[start]) else {
                    start += 1
                    continue
                }
                var end = start
                while end < characters.count, UsageReport.isHan(characters[end]) { end += 1 }
                let run = Array(characters[start..<end])
                let syllables = Pinyin.syllables(of: String(run))
                if syllables.count == run.count {
                    let codes = syllables.map(SoundClass.code)
                    let edges = scan.boundaries[sentence]
                    for length in lengths where length <= run.count {
                        // Only what begins and ends where the segmenter's words do: a
                        // window across the middle of a word, 程式明 out of 程式明天,
                        // is no word anybody said.
                        for offset in 0...(run.count - length)
                        where edges.contains(start + offset)
                            && edges.contains(start + offset + length)
                        {
                            let window = codes[offset..<(offset + length)]
                            candidates.removeAll(keepingCapacity: true)
                            for number in index[SoundClass.key(window, skipping: nil)] ?? [] {
                                candidates.append(number)
                            }
                            if length >= 3 {
                                for position in 0..<min(length, SoundClass.packed) {
                                    for number in index[SoundClass.key(window, skipping: position)]
                                        ?? [] where !candidates.contains(number)
                                    {
                                        candidates.append(number)
                                    }
                                }
                            }
                            guard !candidates.isEmpty else { continue }
                            let slice = run[offset..<(offset + length)]
                            // Most windows that sound like a word are that word.
                            candidates.removeAll { targets[$0].characters.elementsEqual(slice) }
                            guard !candidates.isEmpty else { continue }
                            let written = String(slice)
                            guard !known.contains(written) else { continue }
                            for number in candidates {
                                let target = targets[number]
                                let pair = Pair(written: written, target: number)
                                let similarity: Double
                                if let earlier = verdicts[pair] {
                                    similarity = earlier
                                } else {
                                    let sound = PhoneticMatcher.Sound(
                                        text: written,
                                        syllables: Array(syllables[offset..<(offset + length)]))
                                    similarity = matcher.similarity(sound, target.sound)
                                    verdicts[pair] = similarity
                                }
                                // Two syllables collide with too much: only the same
                                // onsets and rhymes, tones aside.
                                let enough =
                                    length < 3
                                    ? zip(
                                        syllables[offset..<(offset + length)],
                                        target.sound.syllables
                                    )
                                    .allSatisfy { $0.initial == $1.initial && $0.final == $1.final }
                                    : similarity >= PhoneticMatcher.candidateThreshold
                                guard enough else { continue }
                                found[written, default: [:]][number, default: Found()].places.add(
                                    Place(
                                        sentence: sentence, start: start + offset, length: length),
                                    keeping: limits.examples)
                                found[written]?[number]?.similarity = similarity
                            }
                        }
                    }
                }
                start = end
            }
        }

        var terms: [UsageReport.NearMiss] = []
        var own: [UsageReport.NearMiss] = []
        for (written, byTarget) in found {
            // Only the closest of the terms it sounds like.
            guard
                let (number, best) = byTarget.max(by: {
                    ($0.value.similarity, -$0.key) < ($1.value.similarity, -$1.key)
                })
            else { continue }
            let target = targets[number]
            let count = best.places.count
            // A word of the person's own is only proposed over one used less.
            if target.category == nil, count >= target.count { continue }
            let miss = UsageReport.NearMiss(
                written: scan.spelling(written, count: count, places: best.places, texts: texts),
                soundsLike: target.text, category: target.category, targetCount: target.count,
                similarity: best.similarity, isOrdinaryWord: false)
            if target.category == nil { own.append(miss) } else { terms.append(miss) }
        }
        func ranked(_ misses: [UsageReport.NearMiss]) -> [UsageReport.NearMiss] {
            misses
                .sorted {
                    $0.written.count != $1.written.count
                        ? $0.written.count > $1.written.count
                        : $0.similarity != $1.similarity
                            ? $0.similarity > $1.similarity : $0.written.text < $1.written.text
                }
                .prefix(limits.shown)
                .map { miss in
                    var miss = miss
                    miss.isOrdinaryWord = PhoneticMatcher.isSingleLexicalWord(miss.written.text)
                    return miss
                }
        }
        return (ranked(terms), ranked(own))
    }
}

/// A syllable reduced to what it may be confused with, for finding what to compare.
enum SoundClass {

    /// How many syllables a key holds. A longer term is keyed by its first six.
    static let packed = 6
    private static let wildcard: UInt64 = 0x3FF

    /// Onsets and rhymes numbered by the confusion sets they are in, each set joined with
    /// every set it shares one with: a coarser grouping than any one confusion, so that
    /// nothing confusable is ever told apart.
    private static let initials = classes(PhoneticMatcher.confusableInitials)
    private static let finals = classes(PhoneticMatcher.confusableFinals)

    private static func classes(_ sets: [Set<String>]) -> [String: UInt16] {
        var groups: [Set<String>] = []
        for set in sets {
            var merged = set
            groups.removeAll { group in
                guard !group.isDisjoint(with: merged) else { return false }
                merged.formUnion(group)
                return true
            }
            groups.append(merged)
        }
        var numbers: [String: UInt16] = [:]
        for (number, group) in groups.enumerated() {
            for member in group { numbers[member] = UInt16(number + 1) }
        }
        return numbers
    }

    /// Five bits for the onset and five for the rhyme. The sets make fewer than sixteen
    /// classes of each; one in no set gets a number from sixteen up, from its letters,
    /// which it may share with another and which only means a comparison more.
    static func code(_ syllable: Syllable) -> UInt16 {
        func number(_ part: String, in table: [String: UInt16]) -> UInt16 {
            if let known = table[part] { return known }
            let hash = part.unicodeScalars.reduce(UInt32(7)) { $0 &* 31 &+ $1.value }
            return 16 + UInt16(hash % 16)
        }
        return number(syllable.initial, in: initials) << 5 | number(syllable.final, in: finals)
    }

    /// The classes of up to six syllables and how many there are, with one of them left
    /// out when `skipping` says which.
    static func key(_ codes: ArraySlice<UInt16>, skipping: Int?) -> UInt64 {
        var key = UInt64(min(codes.count, 15)) << 60
        for (position, code) in codes.prefix(packed).enumerated() {
            let value = position == skipping ? wildcard : UInt64(code & 0x3FF)
            key |= value << UInt64(position * 10)
        }
        return key
    }
}

// MARK: - Printed

extension UsageReport {

    /// The report as it is printed, for a person to read and say yes or no to.
    public var rendered: String {
        var lines: [String] = []
        let days = DateFormatter()
        days.dateFormat = "yyyy-MM-dd"
        if let first, let last {
            lines.append(
                "保留的句子：\(sentences) 句，\(days.string(from: first)) 到 \(days.string(from: last))")
        } else {
            lines.append("保留的句子：0 句")
            return lines.joined(separator: "\n") + "\n"
        }

        section("最常用的詞", into: &lines) {
            var said: [String] = []
            if !words.isEmpty { said.append(Self.list(words)) }
            if !latinWords.isEmpty { said.append("英文：" + Self.list(latinWords)) }
            return said
        }
        section("常連在一起說、系統不當成一個詞的（可能是值得放進字典的名字或術語）", into: &lines) {
            runs.isEmpty ? [] : [Self.list(runs)]
        }
        section("念起來一樣、寫法不同的詞（看前後文，可能有聽錯的）", into: &lines) {
            soundAlikes.flatMap { group -> [String] in
                [group.spellings.map { "\($0.text) \($0.count)" }.joined(separator: "／")]
                    + group.spellings.map { "  \($0.text)：" + Self.quoted($0.examples) }
            }
        }
        section("念起來像字典裡的詞、寫法卻不同", into: &lines) {
            nearTerms.flatMap { miss in
                [
                    "\(miss.written.text) \(miss.written.count) 次，像「\(miss.soundsLike)」"
                        + (miss.category.map { "（\($0)）" } ?? "")
                        + (miss.isOrdinaryWord ? "；它本身也是常見的詞" : ""),
                    "  " + Self.quoted(miss.written.examples),
                ]
            }
        }
        section("念起來像你常說的詞、寫法卻不同", into: &lines) {
            nearWords.flatMap { miss in
                [
                    "\(miss.written.text) \(miss.written.count) 次，像你說過 \(miss.targetCount) 次的「\(miss.soundsLike)」"
                        + (miss.isOrdinaryWord ? "；它本身也是常見的詞" : ""),
                    "  " + Self.quoted(miss.written.examples),
                ]
            }
        }
        section("字典和規則改得最多的", into: &lines) {
            var said = corrections.map { Self.describe($0) }
            let routineWords = [
                (ChangeSummary.Routine.script, "簡轉繁"), (.punctuation, "標點"), (.spacing, "空格"),
            ]
            .compactMap { kind, name in routine[kind].map { "\(name) \($0) 處" } }
            if !routineWords.isEmpty { said.append("另外：" + routineWords.joined(separator: "、")) }
            if !suggestions.isEmpty {
                said.append("提議過、因為不夠確定而沒有改的：")
                said += suggestions.map { "  " + Self.describe($0) }
            }
            if unexplained > 0 { said.append("另有 \(unexplained) 句有改動，但沒有記下改了什麼。") }
            return said
        }
        lines.append("")
        lines.append("這份報告只印在這裡，沒有寫進任何檔案，字典和規則都沒有動。")
        return lines.joined(separator: "\n") + "\n"
    }

    private func section(
        _ title: String, into lines: inout [String], _ body: () -> [String]
    ) {
        lines.append("")
        lines.append(title)
        let said = body()
        lines += said.isEmpty ? ["  （沒有）"] : said.map { $0.hasPrefix("  ") ? "  " + $0 : "  " + $0 }
    }

    private static func list(_ tallies: [Tally]) -> String {
        tallies.map { "\($0.text) \($0.count)" }.joined(separator: "、")
    }

    private static func quoted(_ examples: [String]) -> String {
        examples.map { "「\($0)」" }.joined(separator: " ")
    }

    private static func describe(_ change: Correction) -> String {
        let by =
            switch change.layer {
            case .dictionary: "字典" + (change.source.map { " \($0)" } ?? "")
            case .rule: "規則" + (change.source.map { " \($0)" } ?? "")
            default: change.layer.rawValue
            }
        let original = change.original.isEmpty ? "（無）" : change.original
        let written = change.written.isEmpty ? "（去掉）" : change.written
        return "\(original) → \(written)（\(by)）\(change.count) 次"
    }
}
