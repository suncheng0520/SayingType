import Foundation

/// The tokenizer Qwen models use: byte-level BPE, read from the two files a model ships.
///
/// Written here rather than taken from a tokenizer library because the whole of it is this
/// file, and the library would be three more packages in a tool whose promise rests on
/// having few. What it has to get right is narrow. Going in, only the prompt is encoded:
/// a handful of fixed words and the vocabulary list. Coming out, token numbers become text.
///
/// The scheme, for whoever reads this next. Text is normalised to NFC and cut into pieces
/// by a fixed pattern, so that a merge never crosses from a word into the space or the
/// punctuation beside it. Each piece becomes its UTF-8 bytes, and each byte is written as
/// one printable character, because the vocabulary file is JSON and cannot hold raw bytes.
/// Then adjacent pairs are joined, always the pair listed earliest in `merges.txt` first,
/// until no listed pair is left. What remains is looked up in `vocab.json`.
struct ByteLevelTokenizer: Sendable {

    enum LoadError: Error, CustomStringConvertible {
        case unreadable(String)
        case malformed(String)

        var description: String {
            switch self {
            case .unreadable(let detail): "could not read the tokenizer: \(detail)"
            case .malformed(let detail): "the tokenizer files are not what was expected: \(detail)"
            }
        }
    }

    private struct Pair: Hashable {
        let left: String
        let right: String
    }

    /// Token text, in the vocabulary file's byte-as-character spelling, to its number.
    private let vocabulary: [String: Int]
    /// The bytes each ordinary token stands for, by number. Empty where there is none.
    private let bytes: [[UInt8]]
    /// How early each pair appears in the merge list. Lower joins first.
    private let ranks: [Pair: Int]
    /// The tokens a model adds on top of the vocabulary, by spelling: the markers that
    /// frame a conversation and the audio. None of them is ever produced by `encode`.
    let addedTokens: [String: Int]
    private let addedNumbers: Set<Int>

    /// Reads `vocab.json`, `merges.txt` and `tokenizer_config.json` from a model folder.
    init(folder: URL) throws {
        func read(_ name: String) throws -> Data {
            do {
                return try Data(contentsOf: folder.appendingPathComponent(name))
            } catch {
                throw LoadError.unreadable("\(name): \(error.localizedDescription)")
            }
        }
        guard
            let vocabulary = try JSONSerialization.jsonObject(with: read("vocab.json"))
                as? [String: Int]
        else { throw LoadError.malformed("vocab.json is not a map from token to number") }

        var added: [String: Int] = [:]
        if let config = try JSONSerialization.jsonObject(with: read("tokenizer_config.json"))
            as? [String: Any],
            let decoder = config["added_tokens_decoder"] as? [String: [String: Any]]
        {
            for (number, description) in decoder {
                guard let number = Int(number), let content = description["content"] as? String
                else { throw LoadError.malformed("an added token has no number or no text") }
                added[content] = number
            }
        }
        guard let merges = String(data: try read("merges.txt"), encoding: .utf8) else {
            throw LoadError.malformed("merges.txt is not UTF-8")
        }
        try self.init(vocabulary: vocabulary, merges: merges, addedTokens: added)
    }

    /// - Parameters:
    ///   - vocabulary: token spelling to number, as in `vocab.json`.
    ///   - merges: the text of `merges.txt`: one pair a line, earliest first.
    ///   - addedTokens: marker spelling to number.
    init(vocabulary: [String: Int], merges: String, addedTokens: [String: Int] = [:]) throws {
        // Every byte must be a token in its own right. That is what makes the scheme total:
        // whatever the text, the worst case is one token a byte, never an unknown.
        for byte in UInt8.min...UInt8.max where vocabulary[Self.symbol(for: byte)] == nil {
            throw LoadError.malformed("byte \(byte) has no token")
        }
        var ranks: [Pair: Int] = [:]
        // Split on bytes, not characters: Swift would read a carriage return and a line
        // feed as one character and fail to split there.
        for line in merges.utf8.split(separator: UInt8(ascii: "\n")) {
            if line.starts(with: "#version".utf8) { continue }
            let parts = line.split(separator: UInt8(ascii: " "), omittingEmptySubsequences: false)
            guard parts.count == 2, let left = String(parts[0]), let right = String(parts[1]),
                !left.isEmpty, !right.isEmpty
            else {
                throw LoadError.malformed(
                    "merge line “\(String(line) ?? "?")” is not a pair")
            }
            let line = "\(left) \(right)"
            let pair = Pair(left: left, right: right)
            // A merge whose result has no number could be applied and then not written
            // down, losing text. Refusing the file is better than that.
            guard vocabulary[pair.left + pair.right] != nil else {
                throw LoadError.malformed("merging “\(line)” gives a token with no number")
            }
            if ranks[pair] == nil { ranks[pair] = ranks.count }
        }

        let highest = max(vocabulary.values.max() ?? 0, addedTokens.values.max() ?? 0)
        var bytes = [[UInt8]](repeating: [], count: highest + 1)
        for (token, number) in vocabulary {
            guard number >= 0 else { throw LoadError.malformed("token number \(number)") }
            var spelled: [UInt8] = []
            spelled.reserveCapacity(token.unicodeScalars.count)
            for scalar in token.unicodeScalars {
                guard let byte = Self.byteForSymbol[scalar] else {
                    throw LoadError.malformed("token “\(token)” is not spelled in bytes")
                }
                spelled.append(byte)
            }
            bytes[number] = spelled
        }
        self.vocabulary = vocabulary
        self.bytes = bytes
        self.ranks = ranks
        self.addedTokens = addedTokens
        addedNumbers = Set(addedTokens.values)
    }

    /// Text to token numbers.
    ///
    /// The whole string is treated as ordinary text. A marker's spelling appearing in it,
    /// `<|im_end|>` typed into a dictionary entry for instance, comes out as the characters
    /// it is written with and not as the marker, so nothing in a user's vocabulary can end
    /// the prompt early or pose as the audio.
    func encode(_ text: String) -> [Int] {
        let normalised = text.precomposedStringWithCanonicalMapping
        var numbers: [Int] = []
        for piece in Self.pieces(of: normalised) {
            for symbol in merged(piece) {
                // Present by construction: bytes are checked at load, and a merge is only
                // accepted when its result is in the vocabulary.
                if let number = vocabulary[symbol] { numbers.append(number) }
            }
        }
        return numbers
    }

    /// Token numbers to text. Markers are left out: they are not something that was said.
    ///
    /// Bytes are gathered across tokens before being read as UTF-8, because one character
    /// can be split between two tokens. Bytes that still do not form a character become
    /// U+FFFD rather than being dropped, so a damaged answer looks damaged.
    func decode(_ numbers: [Int]) -> String {
        var gathered: [UInt8] = []
        for number in numbers where !addedNumbers.contains(number) && bytes.indices.contains(number)
        {
            gathered.append(contentsOf: bytes[number])
        }
        return String(decoding: gathered, as: UTF8.self)
    }

    func isAdded(_ number: Int) -> Bool { addedNumbers.contains(number) }

    // MARK: - Pieces

    /// The pattern that cuts text into pieces, as Qwen's tokenizer defines it: English
    /// contractions, a run of letters with at most one leading non-letter, a single digit,
    /// a run of punctuation with at most one leading space, and runs of whitespace.
    ///
    /// The original is written for a different regular-expression engine, whose `\s` is
    /// Unicode's White_Space property. ICU's `\s` is narrower, so the property is spelled
    /// out here.
    private static let piecePattern: NSRegularExpression = {
        let space = #"\p{White_Space}"#
        let pattern =
            #"(?i:'s|'t|'re|'ve|'m|'ll|'d)"#
            + #"|[^\r\n\p{L}\p{N}]?\p{L}+"#
            + #"|\p{N}"#
            + #"| ?[^\#(space)\p{L}\p{N}]+[\r\n]*"#
            + #"|\#(space)*[\r\n]+"#
            + #"|\#(space)+(?!\P{White_Space})"#
            + #"|\#(space)+"#
        // The pattern is a constant, so failing to compile is a programming error.
        // swift-format-ignore: NeverUseForceTry
        return try! NSRegularExpression(pattern: pattern)
    }()

    static func pieces(of text: String) -> [String] {
        let whole = text as NSString
        var pieces: [String] = []
        var position = 0
        let everything = NSRange(location: 0, length: whole.length)
        for match in piecePattern.matches(in: text, range: everything) where match.range.length > 0
        {
            // Whatever the pattern skipped is still text and still has to be encoded.
            if match.range.location > position {
                pieces.append(
                    whole.substring(
                        with: NSRange(location: position, length: match.range.location - position)))
            }
            pieces.append(whole.substring(with: match.range))
            position = match.range.location + match.range.length
        }
        if position < whole.length { pieces.append(whole.substring(from: position)) }
        return pieces
    }

    // MARK: - Merging

    /// One piece, as the fewest symbols the merge list allows.
    private func merged(_ piece: String) -> [String] {
        var symbols = piece.utf8.map(Self.symbol(for:))
        while symbols.count > 1 {
            var best: (rank: Int, pair: Pair)?
            for index in 0..<(symbols.count - 1) {
                let pair = Pair(left: symbols[index], right: symbols[index + 1])
                if let rank = ranks[pair], rank < (best?.rank ?? .max) { best = (rank, pair) }
            }
            guard let chosen = best?.pair else { break }
            var joined: [String] = []
            joined.reserveCapacity(symbols.count)
            var index = 0
            while index < symbols.count {
                if index + 1 < symbols.count, symbols[index] == chosen.left,
                    symbols[index + 1] == chosen.right
                {
                    joined.append(chosen.left + chosen.right)
                    index += 2
                } else {
                    joined.append(symbols[index])
                    index += 1
                }
            }
            symbols = joined
        }
        return symbols
    }

    // MARK: - Bytes as characters

    /// The character each byte is written as in the vocabulary file.
    ///
    /// Printable Latin-1 characters stand for themselves. The rest, control characters,
    /// the space, and a few that do not display, are moved up past U+0100 in order, which
    /// is why a leading space shows as `Ġ` in the files.
    private static let symbolForByte: [String] = {
        var symbols: [String] = []
        var displaced: UInt32 = 0
        for byte in UInt32(0)...255 {
            let printable =
                (33...126).contains(byte) || (161...172).contains(byte)
                || (174...255).contains(byte)
            let value = printable ? byte : 256 + displaced
            if !printable { displaced += 1 }
            // Every value here is below U+0200, so it is always a scalar.
            symbols.append(String(Character(Unicode.Scalar(value) ?? " ")))
        }
        return symbols
    }()

    private static let byteForSymbol: [Unicode.Scalar: UInt8] = {
        var bytes: [Unicode.Scalar: UInt8] = [:]
        for (byte, symbol) in symbolForByte.enumerated() {
            if let scalar = symbol.unicodeScalars.first { bytes[scalar] = UInt8(byte) }
        }
        return bytes
    }()

    static func symbol(for byte: UInt8) -> String { symbolForByte[Int(byte)] }
}
