import Foundation

@testable import Qwen3ASREngine

/// A tokenizer small enough to reason about: every byte, a few merges, and the markers
/// Qwen3-ASR frames its prompt with. The real one is 4 MB of files that are not in the
/// repository, and what is under test is the mechanism, which does not depend on its size.
enum TestTokenizer {

    /// The markers, numbered from 1000 so that they cannot collide with anything merged.
    static let markers: [String: Int] = [
        "<|endoftext|>": 1000, "<|im_start|>": 1001, "<|im_end|>": 1002,
        "<|audio_start|>": 1003, "<|audio_end|>": 1004, "<|audio_pad|>": 1005,
        "<asr_text>": 1006,
    ]

    /// Merges that make `language`, ` None` and ` Chinese` one token each, as they are in
    /// the real vocabulary, plus `ab` and `abc` for testing the order merges apply in.
    static let standardMerges = [
        "a b", "ab c",
        "l a", "n g", "u a", "g e", "la ng", "ua ge", "lang uage",
        "Ġ N", "o n", "ĠN on", "ĠNon e",
        "Ġ C", "h i", "n e", "s e", "ĠC hi", "ĠChi ne", "ĠChine se",
    ]

    static func make(
        merges: [String] = standardMerges, markers: [String: Int] = markers
    ) throws -> ByteLevelTokenizer {
        var vocabulary: [String: Int] = [:]
        for byte in UInt8.min...UInt8.max {
            vocabulary[ByteLevelTokenizer.symbol(for: byte)] = Int(byte)
        }
        for merge in merges {
            let joined = merge.replacingOccurrences(of: " ", with: "")
            if vocabulary[joined] == nil { vocabulary[joined] = vocabulary.count }
        }
        return try ByteLevelTokenizer(
            vocabulary: vocabulary,
            merges: "#version: 0.2\n" + merges.joined(separator: "\n") + "\n",
            addedTokens: markers)
    }

    /// The number a token spelled this way has, for writing expectations legibly.
    static func number(_ spelling: String, in tokenizer: ByteLevelTokenizer) -> Int? {
        let numbers = tokenizer.encode(spelling)
        return numbers.count == 1 ? numbers[0] : nil
    }
}
