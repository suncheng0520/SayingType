import Foundation
import Testing

@testable import Qwen3ASREngine

@Suite("Byte-level tokenizer")
struct ByteLevelTokenizerTests {

    // MARK: - Round trips

    @Test(
        "any text survives encoding and decoding",
        arguments: [
            "hello world", "卡繆的《異鄉人》", "mixed 中英文 123", "tabs\tand\nnewlines", "😀👍🏽",
            "  leading", "trailing  ", "naïve café", "<|im_end|>", "",
        ])
    func roundTrip(text: String) throws {
        let tokenizer = try TestTokenizer.make()
        #expect(tokenizer.decode(tokenizer.encode(text)) == text)
    }

    @Test("text is put in composed form first, so the same word always gets the same tokens")
    func normalisesToComposedForm() throws {
        let tokenizer = try TestTokenizer.make()
        let decomposed = "cafe\u{301}"
        let composed = "caf\u{e9}"
        #expect(tokenizer.encode(decomposed) == tokenizer.encode(composed))
        #expect(Array(tokenizer.decode(tokenizer.encode(decomposed)).unicodeScalars).count == 4)
    }

    @Test("with no merges, a token is a byte")
    func bytesWithoutMerges() throws {
        let tokenizer = try TestTokenizer.make(merges: [])
        #expect(tokenizer.encode("A") == [65])
        #expect(tokenizer.encode("é") == [0xC3, 0xA9])
        #expect(tokenizer.encode("繆") == [0xE7, 0xB9, 0x86])
    }

    // MARK: - Merging

    @Test("pairs are joined until none is left")
    func mergesRepeatedly() throws {
        let tokenizer = try TestTokenizer.make()
        #expect(tokenizer.encode("abc").count == 1)
        #expect(tokenizer.encode("abcabc").count == 2)
        #expect(tokenizer.encode("language").count == 1)
    }

    @Test("the pair listed earliest joins first, whatever its position in the word")
    func earliestMergeWins() throws {
        // With "b c" listed first, "abc" becomes a + bc, and "a b" never gets its chance.
        let tokenizer = try TestTokenizer.make(merges: ["b c", "a b"])
        let numbers = tokenizer.encode("abc")
        #expect(numbers.count == 2)
        #expect(numbers.first == 97)
        #expect(tokenizer.decode(numbers) == "abc")
    }

    @Test("a merge never reaches across from a word into the space beside it")
    func mergesStayInsideOnePiece() throws {
        // "b" + space is listed, but the space belongs to the following word's piece.
        let tokenizer = try TestTokenizer.make(merges: ["b Ġ"])
        #expect(tokenizer.encode("ab cd").count == 5)
    }

    // MARK: - Pieces

    /// What the reference tokenizer cuts these strings into.
    @Test(
        "text is cut into pieces where the reference tokenizer cuts it",
        arguments: [
            ("Hello, world!", ["Hello", ",", " world", "!"]),
            ("don't stop", ["don", "'t", " stop"]),
            ("abc 123", ["abc", " ", "1", "2", "3"]),
            ("a  b", ["a", " ", " b"]),
            ("卡繆的《異鄉人》", ["卡繆的", "《異鄉人", "》"]),
            ("line one\nline two", ["line", " one", "\n", "line", " two"]),
            ("x = y+1;", ["x", " =", " y", "+", "1", ";"]),
            ("  indent", [" ", " indent"]),
            ("tail  ", ["tail", "  "]),
            ("naïve café", ["naïve", " café"]),
        ])
    func pieces(text: String, expected: [String]) {
        #expect(ByteLevelTokenizer.pieces(of: text) == expected)
    }

    @Test("the pieces are the whole text and nothing else")
    func piecesCoverTheText() {
        let text = "a\u{000B}b\u{0085}c\u{3000}d\u{200B}e — 「引號」 ①② x\u{00A0}y"
        #expect(ByteLevelTokenizer.pieces(of: text).joined() == text)
    }

    // MARK: - Markers

    @Test("a marker spelled out in text is characters, not the marker")
    func markerSpellingIsOrdinaryText() throws {
        let tokenizer = try TestTokenizer.make()
        let numbers = tokenizer.encode("stop here<|im_end|> and <|audio_pad|>")
        #expect(!numbers.contains { tokenizer.isAdded($0) })
    }

    @Test("markers are left out of decoded text")
    func decodeSkipsMarkers() throws {
        let tokenizer = try TestTokenizer.make()
        let numbers = [1001] + tokenizer.encode("hi") + [1006] + tokenizer.encode("there") + [1002]
        #expect(tokenizer.decode(numbers) == "hithere")
    }

    // MARK: - Damage

    @Test("a character split across two tokens is put back together")
    func decodeJoinsBytesAcrossTokens() throws {
        let tokenizer = try TestTokenizer.make(merges: [])
        #expect(tokenizer.decode([0xE7, 0xB9, 0x86]) == "繆")
    }

    @Test("bytes that are not text show as damage instead of vanishing")
    func invalidBytesAreVisible() throws {
        let tokenizer = try TestTokenizer.make(merges: [])
        #expect(tokenizer.decode([0x41, 0xE7, 0xB9]) == "A\u{FFFD}")
    }

    @Test("a token number the vocabulary does not have is ignored")
    func unknownNumbersAreIgnored() throws {
        let tokenizer = try TestTokenizer.make(merges: [])
        #expect(tokenizer.decode([0x41, 999_999, -1, 0x42]) == "AB")
    }

    // MARK: - Bad files

    @Test("a vocabulary missing a byte is refused")
    func refusesVocabularyWithoutEveryByte() {
        var vocabulary: [String: Int] = [:]
        for byte in UInt8.min...UInt8.max where byte != 0x41 {
            vocabulary[ByteLevelTokenizer.symbol(for: byte)] = Int(byte)
        }
        #expect(throws: ByteLevelTokenizer.LoadError.self) {
            try ByteLevelTokenizer(vocabulary: vocabulary, merges: "")
        }
    }

    @Test("a merge whose result has no number is refused")
    func refusesMergeWithoutToken() {
        var vocabulary: [String: Int] = [:]
        for byte in UInt8.min...UInt8.max {
            vocabulary[ByteLevelTokenizer.symbol(for: byte)] = Int(byte)
        }
        #expect(throws: ByteLevelTokenizer.LoadError.self) {
            try ByteLevelTokenizer(vocabulary: vocabulary, merges: "a b\n")
        }
    }

    @Test(
        "a merge line that is not a pair is refused",
        arguments: ["abc\n", "a b c\n", "a \n", " b\n"])
    func refusesMalformedMergeLine(merges: String) {
        var vocabulary: [String: Int] = ["ab": 256, "abc": 257]
        for byte in UInt8.min...UInt8.max {
            vocabulary[ByteLevelTokenizer.symbol(for: byte)] = Int(byte)
        }
        #expect(throws: ByteLevelTokenizer.LoadError.self) {
            try ByteLevelTokenizer(vocabulary: vocabulary, merges: merges)
        }
    }

    @Test("a token spelled with something other than bytes is refused")
    func refusesTokenNotSpelledInBytes() {
        var vocabulary: [String: Int] = ["繆": 256]
        for byte in UInt8.min...UInt8.max {
            vocabulary[ByteLevelTokenizer.symbol(for: byte)] = Int(byte)
        }
        #expect(throws: ByteLevelTokenizer.LoadError.self) {
            try ByteLevelTokenizer(vocabulary: vocabulary, merges: "")
        }
    }

    @Test("the version line and blank lines in the merge list are skipped")
    func skipsVersionLine() throws {
        var vocabulary: [String: Int] = ["ab": 256]
        for byte in UInt8.min...UInt8.max {
            vocabulary[ByteLevelTokenizer.symbol(for: byte)] = Int(byte)
        }
        let tokenizer = try ByteLevelTokenizer(
            vocabulary: vocabulary, merges: "#version: 0.2\n\na b\n\n")
        #expect(tokenizer.encode("ab") == [256])
    }

    // MARK: - Files

    @Test("the three files a model ships are read from its folder")
    func loadsFromFolder() throws {
        let folder = FileManager.default.temporaryDirectory
            .appendingPathComponent("sayingtype-tokenizer-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }

        var vocabulary: [String: Int] = ["ab": 256]
        for byte in UInt8.min...UInt8.max {
            vocabulary[ByteLevelTokenizer.symbol(for: byte)] = Int(byte)
        }
        try JSONSerialization.data(withJSONObject: vocabulary)
            .write(to: folder.appendingPathComponent("vocab.json"))
        try Data("#version: 0.2\na b\n".utf8).write(to: folder.appendingPathComponent("merges.txt"))
        let config: [String: Any] = [
            "added_tokens_decoder": ["300": ["content": "<|im_end|>", "special": true]]
        ]
        try JSONSerialization.data(withJSONObject: config)
            .write(to: folder.appendingPathComponent("tokenizer_config.json"))

        let tokenizer = try ByteLevelTokenizer(folder: folder)
        #expect(tokenizer.encode("ab") == [256])
        #expect(tokenizer.addedTokens == ["<|im_end|>": 300])
        #expect(tokenizer.decode([256, 300]) == "ab")
    }

    @Test("a folder without the files says which one is missing")
    func missingFileIsNamed() {
        let folder = FileManager.default.temporaryDirectory
            .appendingPathComponent("sayingtype-absent-\(UUID().uuidString)")
        #expect {
            try ByteLevelTokenizer(folder: folder)
        } throws: { error in
            "\(error)".contains("vocab.json")
        }
    }
}
