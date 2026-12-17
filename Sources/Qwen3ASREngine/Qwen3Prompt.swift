import Foundation

/// The token sequence Qwen3-ASR is given: who is speaking, the audio, and where to answer.
///
/// The model is a chat model with ears. It reads a system turn, a user turn that is nothing
/// but the audio, and the opening of its own turn, and continues from there:
///
///     <|im_start|>system
///     {context}<|im_end|>
///     <|im_start|>user
///     <|audio_start|><|audio_pad|>…<|audio_end|><|im_end|>
///     <|im_start|>assistant
///     language Chinese<asr_text>…
///
/// The system turn is where vocabulary goes, as plain text; the model was trained to treat
/// whatever is written there as words it may be about to hear. Each `<|audio_pad|>` is a
/// placeholder the encoder's output replaces, one for one, so their number has to be exactly
/// what the encoder will produce for this length of audio.
///
/// The model's own turn always begins `language`, then the name of a language, then
/// `<asr_text>` and the transcript. That second word is worth more than it looks. Over a
/// recording with no speech in it the model writes `None` there, and that is the only
/// reliable sign of silence it gives: told the language outright and handed three seconds
/// of nothing, it wrote "嗯。", and with a vocabulary in the system turn it recited the
/// vocabulary. So the prompt stops after `language` and the model is asked. If it answers
/// `None`, nothing was said. Otherwise its answer is set aside and the language is written
/// for it, because left to choose it sometimes calls a Mandarin sentence with two English
/// names in it English.
struct Qwen3Prompt {

    enum PromptError: Error, CustomStringConvertible {
        case missingMarker(String)

        var description: String {
            switch self {
            case .missingMarker(let marker):
                "the model's tokenizer has no \(marker) token, so this is not a Qwen3-ASR model"
            }
        }
    }

    let tokenizer: ByteLevelTokenizer
    /// Stands in for one frame of encoded audio.
    let audioPlaceholder: Int
    /// The model writes this between naming the language and the transcript.
    let transcriptStart: Int
    /// Either of these ends the answer.
    let endings: Set<Int>
    /// What the model writes in place of a language when it heard no speech. Nil if this
    /// tokenizer does not spell it as one token, in which case silence goes undetected.
    let noLanguage: Int?

    private let turnStart: Int
    private let turnEnd: Int
    private let audioStart: Int
    private let audioEnd: Int
    /// The word the model's turn begins with.
    private let languageWord: [Int]

    init(tokenizer: ByteLevelTokenizer) throws {
        func marker(_ spelling: String) throws -> Int {
            guard let number = tokenizer.addedTokens[spelling] else {
                throw PromptError.missingMarker(spelling)
            }
            return number
        }
        self.tokenizer = tokenizer
        turnStart = try marker("<|im_start|>")
        turnEnd = try marker("<|im_end|>")
        audioStart = try marker("<|audio_start|>")
        audioEnd = try marker("<|audio_end|>")
        audioPlaceholder = try marker("<|audio_pad|>")
        transcriptStart = try marker("<asr_text>")
        endings = [turnEnd, try marker("<|endoftext|>")]
        languageWord = tokenizer.encode("language")
        let none = Self.continuation(of: languageWord, in: tokenizer.encode("language None"))
        noLanguage = none?.count == 1 ? none?.first : nil
    }

    /// Everything up to the point where the model names the language.
    ///
    /// - Parameters:
    ///   - audioTokenCount: how many frames the encoder will produce.
    ///   - context: words to listen for, as plain text. May be empty.
    func opening(audioTokenCount: Int, context: String) -> [Int] {
        var tokens = [turnStart]
        tokens += tokenizer.encode("system\n" + context)
        tokens += [turnEnd]
        tokens += tokenizer.encode("\n")
        tokens += [turnStart]
        tokens += tokenizer.encode("user\n")
        tokens += [audioStart]
        tokens += [Int](repeating: audioPlaceholder, count: max(0, audioTokenCount))
        tokens += [audioEnd, turnEnd]
        tokens += tokenizer.encode("\n")
        tokens += [turnStart]
        tokens += tokenizer.encode("assistant\n")
        tokens += languageWord
        return tokens
    }

    /// What follows the opening when the language is decided for the model: its name, and
    /// the marker after which the transcript begins.
    func naming(_ language: String) -> [Int] {
        let named = tokenizer.encode("language " + language)
        return (Self.continuation(of: languageWord, in: named) ?? named) + [transcriptStart]
    }

    /// `whole` without `start` at its front, or nil if it does not begin that way.
    private static func continuation(of start: [Int], in whole: [Int]) -> [Int]? {
        whole.starts(with: start) ? Array(whole[start.count...]) : nil
    }

    /// The transcript in what the model wrote.
    ///
    /// When the language was written for it, all of it. When it named the language itself,
    /// what follows the marker.
    func transcript(from generated: [Int]) -> String {
        let spoken =
            generated.lastIndex(of: transcriptStart).map { Array(generated[($0 + 1)...]) }
            ?? generated
        return tokenizer.decode(spoken).trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// The model's name for a language, from the code the rest of the pipeline uses.
    ///
    /// Nil for a language the model was not trained on, which leaves it to decide.
    static func languageName(for code: String) -> String? {
        let primary = code.lowercased().split(whereSeparator: { $0 == "-" || $0 == "_" }).first
        return primary.flatMap { names[String($0)] }
    }

    private static let names: [String: String] = [
        "zh": "Chinese", "en": "English", "yue": "Cantonese", "ar": "Arabic", "de": "German",
        "fr": "French", "es": "Spanish", "pt": "Portuguese", "id": "Indonesian",
        "it": "Italian", "ko": "Korean", "ru": "Russian", "th": "Thai", "vi": "Vietnamese",
        "ja": "Japanese", "tr": "Turkish", "hi": "Hindi", "ms": "Malay", "nl": "Dutch",
        "sv": "Swedish", "da": "Danish", "fi": "Finnish", "pl": "Polish", "cs": "Czech",
        "fil": "Filipino", "tl": "Filipino", "fa": "Persian", "el": "Greek", "ro": "Romanian",
        "hu": "Hungarian", "mk": "Macedonian",
    ]
}
