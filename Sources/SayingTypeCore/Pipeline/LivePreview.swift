import Foundation

/// The text so far, while the person is still speaking.
///
/// A preview and nothing more. What is typed at the cursor is still decided after the key
/// is released, from the whole recording, exactly as it was before this existed. So nothing
/// here can make dictation worse: a preview that is late, wrong or missing costs the person
/// a glance, and the sentence they get is the one they would have got anyway.
///
/// It works by asking the engine again and again for the text of what has been recorded so
/// far. No engine here was built to be fed sound as it arrives, and this needs nothing from
/// one except that it be quick and that it stop when cancelled. The cost is that every
/// attempt starts from the beginning, so an attempt takes longer the longer the person has
/// been speaking. To keep the preview from falling further and further behind, once the
/// recording passes `Pace.longestTail` the earlier part is decoded one last time, up to a
/// quiet moment, and its text is kept; only what follows is decoded again.
///
/// In the core, and not in the app, so that it runs in a test with a made-up engine and no
/// microphone, and so that an app on another platform can use it as it stands.
public struct LivePreview: Sendable {

    /// When to ask, and how much to ask about.
    public struct Pace: Sendable, Equatable {
        /// Seconds recorded before the first attempt. Less than this is rarely a word.
        public var firstAfter: Double
        /// Seconds of new sound before another attempt. A floor, not a schedule: an
        /// attempt that takes longer than this simply makes the next one later.
        public var every: Double
        /// The longest stretch decoded afresh each time, in seconds.
        public var longestTail: Double
        /// How much of the end is always left to be decoded again, in seconds. The last
        /// words said are the ones most likely to change once more is heard.
        public var keptOpen: Double
        public var sampleRate: Double

        public init(
            firstAfter: Double = 0.5,
            every: Double = 0.25,
            longestTail: Double = 10,
            keptOpen: Double = 3,
            sampleRate: Double = 16_000
        ) {
            self.firstAfter = firstAfter
            self.every = every
            self.longestTail = longestTail
            self.keptOpen = keptOpen
            self.sampleRate = sampleRate
        }
    }

    public let pace: Pace
    /// How many samples from the start of the recording have had their text settled.
    public private(set) var settledCount = 0
    /// The text of those samples. It is not decoded again.
    public private(set) var settledText = ""
    /// How much had been recorded at the last attempt.
    private var attemptedCount = 0
    /// What the engine wrote for the unsettled part at the last attempt, as it wrote it.
    private var lastHeard = ""
    private let separator: String

    public init(pace: Pace = Pace(), language: String = "zh") {
        self.pace = pace
        self.separator = Transcript.separator(for: language)
    }

    /// Asks the engine for the text so far, if enough has been said since the last time.
    ///
    /// - Parameter unsettled: everything recorded from `settledCount` onwards.
    /// - Returns: the whole text to show, or nil when it is too soon to ask again.
    /// - Throws: whatever the engine throws, cancellation included, except its report that
    ///   it heard nothing, which is an answer and comes back as empty text.
    public mutating func advance(
        unsettled: [Float],
        engine: any TranscriptionEngine,
        context: RecognitionContext
    ) async throws -> String? {
        let rate = pace.sampleRate
        let total = settledCount + unsettled.count
        guard Double(total) >= pace.firstAfter * rate,
            Double(total - attemptedCount) >= pace.every * rate
        else { return nil }

        var tail = unsettled
        if Double(tail.count) > pace.longestTail * rate {
            let cut = Self.settlingPoint(in: tail, pace: pace)
            let text = try await Self.text(of: Array(tail[..<cut]), engine, context)
            settledText = Self.joined(
                settledText, Self.settled(text, within: lastHeard), separator)
            settledCount += cut
            tail = Array(tail[cut...])
        }
        lastHeard = try await Self.text(of: tail, engine, context)
        attemptedCount = total
        return Self.joined(settledText, Self.unfinished(lastHeard), separator)
    }

    // MARK: - Where two pieces meet

    /// A piece about to be settled, ending the way the engine ended it when it could hear
    /// what came next.
    ///
    /// The piece stops at a quiet moment, and the engine, given it alone, closes it with a
    /// full stop, as it closes everything. But a quiet moment is also where a person
    /// stops to think, halfway through a sentence, and that full stop then stays in the
    /// preview for good: 我昨天讀這本書的時候。想到一件事. So the full stop is not taken from the
    /// piece. It is taken from the attempt before, which heard past this point and wrote
    /// there whatever it judged: a comma, a full stop, or nothing.
    ///
    /// The two attempts need not agree word for word, and often do not. Only the last few
    /// characters of the piece are looked for, near where they are expected. When they
    /// cannot be found there is nothing to go by, and a pause is written as a comma: a
    /// comma where a sentence ended is a small thing, and a full stop in the middle of
    /// one is not.
    static func settled(_ piece: String, within earlier: String) -> String {
        let trimmed = piece.trimmingCharacters(in: .whitespacesAndNewlines)
        let stem = unfinished(trimmed)
        // A question mark says something about what was heard, and stays.
        guard stem != trimmed, let closing = trimmed.last else { return trimmed }
        if let mark = mark(after: stem, in: earlier) { return stem + mark }
        return stem + (closing == "。" ? "，" : ",")
    }

    /// The mark `whole` has where `stem` ends in it: empty when it runs straight on, nil
    /// when the place cannot be found.
    static func mark(after stem: String, in whole: String) -> String? {
        let said = stem.filter(isSpoken)
        let all = Array(whole)
        let spoken = all.indices.filter { isSpoken(all[$0]) }
        guard !said.isEmpty, !spoken.isEmpty else { return nil }

        // How far off the place may be, counted in characters said: one attempt hears a
        // word the other does not.
        let slack = 6
        for length in [6, 4, 3, 2] where length <= said.count {
            let ending = Array(said.suffix(length))
            var found: Int?
            for end in length...max(length, spoken.count) where end <= spoken.count {
                guard abs(end - said.count) <= slack,
                    (0..<length).allSatisfy({ all[spoken[end - length + $0]] == ending[$0] })
                else { continue }
                if found.map({ abs(end - said.count) < abs($0 - said.count) }) ?? true {
                    found = end
                }
            }
            guard let end = found else { continue }
            let next = spoken[end - 1] + 1
            guard next < all.count, closingMarks.contains(all[next]) else { return "" }
            return String(all[next])
        }
        return nil
    }

    /// The marks that can end a clause. An opening bracket belongs to what follows.
    private static let closingMarks: Set<Character> = [
        "，", "。", "？", "！", "、", "；", "：", ",", ".", "?", "!", ";", ":",
    ]

    private static func isSpoken(_ character: Character) -> Bool {
        character.isLetter || character.isNumber
    }

    /// The text without the full stop an engine put at its end.
    ///
    /// An engine that punctuates closes whatever it is given, since for all it knows the
    /// recording is over. Halfway through a sentence that is simply wrong, and it is wrong
    /// in the last character, which is where the person is looking: every attempt would
    /// show a full stop that the next attempt takes away. Only a full stop goes. A question
    /// mark says something about what was heard, and an ellipsis was written on purpose.
    static func unfinished(_ text: String) -> String {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let last = trimmed.last, last == "。" || last == "." else { return trimmed }
        let rest = trimmed.dropLast()
        // "..." is three of them, and not a sentence ending.
        if last == ".", rest.last == "." { return trimmed }
        return String(rest)
    }

    /// Where to stop decoding the beginning again: the quietest moment that leaves at
    /// least `keptOpen` seconds open after it and settles at least a quarter of the tail.
    static func settlingPoint(in tail: [Float], pace: Pace) -> Int {
        let window = max(1, Int(pace.sampleRate / 10))
        let latest = max(window, tail.count - Int(pace.keptOpen * pace.sampleRate))
        let earliest = min(tail.count / 4, max(0, latest - window))
        let cut = AudioSplitting.quietestPoint(
            in: tail, from: earliest, to: latest, window: window)
        return min(max(cut, 1), tail.count)
    }

    private static func text(
        of samples: [Float], _ engine: any TranscriptionEngine, _ context: RecognitionContext
    ) async throws -> String {
        guard !samples.isEmpty else { return "" }
        do {
            return try await engine.transcribe(audio: samples, context: context).text
        } catch TranscriptionError.emptyResult {
            return ""
        }
    }

    private static func joined(_ first: String, _ second: String, _ separator: String) -> String {
        if first.isEmpty { return second }
        if second.isEmpty { return first }
        return first + separator + second
    }
}

// MARK: - Running it

extension LivePreview {

    /// Shows the text so far until cancelled.
    ///
    /// Returns when the task is cancelled, which is how the caller says the key was
    /// released, and also if the engine fails. A failed preview is not reported: the
    /// recording goes on, and the engine will be asked again for the whole of it, where a
    /// failure is the caller's to show.
    ///
    /// - Parameters:
    ///   - recorded: the samples captured so far, from the given index onwards.
    ///   - show: called with each new text, in order. Never called after cancellation.
    public static func run(
        engine: any TranscriptionEngine,
        context: RecognitionContext,
        pace: Pace = Pace(),
        checkingEvery interval: Duration = .milliseconds(50),
        recorded: @Sendable (_ from: Int) async -> [Float],
        show: @Sendable (String) async -> Void
    ) async {
        var preview = LivePreview(pace: pace, language: context.language)
        var shown = ""
        while !Task.isCancelled {
            do {
                let unsettled = await recorded(preview.settledCount)
                if let text = try await preview.advance(
                    unsettled: unsettled, engine: engine, context: context),
                    text != shown, !Task.isCancelled
                {
                    shown = text
                    await show(text)
                }
                try await Task.sleep(for: interval)
            } catch {
                return
            }
        }
    }
}

// MARK: - Fitting it on screen

extension LivePreview {

    /// The end of `text` that fits in `columns`, with a mark in front when the beginning
    /// had to go.
    ///
    /// The end, because that is where the person is: the words just said are the ones they
    /// are checking. A Han character, a kana or a full-width mark takes two columns and a
    /// Latin letter or digit one, which is how they sit in a line of mixed text. Line
    /// breaks become spaces, since the indicator wraps the text itself.
    public static func ending(of text: String, columns: Int) -> String {
        let flat = String(text.map { $0.isNewline ? " " : $0 })
        guard columns > 0 else { return "" }
        var width = 0
        for character in flat { width += Self.columns(of: character) }
        guard width > columns else { return flat }

        // Two columns are kept back for the mark.
        var room = columns - 2
        var kept: [Character] = []
        for character in flat.reversed() {
            let needed = Self.columns(of: character)
            guard needed <= room else { break }
            room -= needed
            kept.append(character)
        }
        var ending = Substring(String(kept.reversed()))
        // A cut inside a Latin word leaves the tail of it, which reads as some other word.
        // The whole word goes, unless it is all there is.
        let lost = flat.dropLast(kept.count)
        if let before = lost.last, isLatinWordCharacter(before),
            let first = ending.first, isLatinWordCharacter(first)
        {
            let rest = ending.drop(while: isLatinWordCharacter)
            if !rest.isEmpty { ending = rest }
        }
        return "…" + ending.drop { $0 == " " }
    }

    private static func isLatinWordCharacter(_ character: Character) -> Bool {
        character.isASCII && (character.isLetter || character.isNumber)
    }

    static func columns(of character: Character) -> Int {
        guard let scalar = character.unicodeScalars.first else { return 0 }
        switch scalar.value {
        case 0x1100...0x115F,  // Hangul Jamo
            0x2E80...0x303E,  // CJK radicals, punctuation such as 、。「」《》
            0x3041...0x33FF,  // kana, bopomofo, enclosed CJK
            0x3400...0x4DBF,  // CJK extension A
            0x4E00...0x9FFF,  // CJK unified ideographs
            0xAC00...0xD7A3,  // Hangul syllables
            0xF900...0xFAFF,  // CJK compatibility ideographs
            0xFE30...0xFE4F,  // CJK compatibility forms
            0xFF00...0xFF60,  // full-width forms, such as ，！？
            0xFFE0...0xFFE6,
            0x1F300...0x1FAFF,  // emoji
            0x20000...0x3FFFD:  // CJK extensions B onwards
            return 2
        default:
            return 1
        }
    }
}
