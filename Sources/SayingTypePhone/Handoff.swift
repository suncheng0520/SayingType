import Foundation

/// One sentence on its way from the phone app to its keyboard.
///
/// On a phone the app that hears and the keyboard that types are two programs. They share
/// no memory, and the one thing they both can open is a folder the system gives the pair
/// of them. So the sentence waits there, in one small file, for the keyboard to take.
public struct Handoff: Codable, Equatable, Sendable {
    public var id: UUID
    /// When the app left it.
    public var date: Date
    public var text: String
    /// The press of the keyboard's key that this sentence answers. The keyboard types a
    /// sentence only in answer to its own press (`KeyDictation`); one that says nothing
    /// here is nobody's to type.
    public var answers: UUID?

    public init(id: UUID = UUID(), date: Date, text: String, answers: UUID? = nil) {
        self.id = id
        self.date = date
        self.text = text
        self.answers = answers
    }
}

/// The one sentence that is waiting for the keyboard, in a folder the app and the keyboard
/// share.
///
/// **This writes dictated text to disk, which nothing else here does unasked**, so it is
/// held to the least that carries a sentence across: one sentence and never a list, each
/// one replacing the one before; taken once, and gone from the disk the moment it is
/// taken; and thrown away unread when it has waited longer than `longestWait`, by
/// whichever of the two programs looks next. The file is its owner's alone, and is asked
/// to be one the system keeps locked while the phone is. It is not the history, and
/// nothing reads it to count or to show.
///
/// **The app leaves a sentence only for the keyboard whose key asked for it**, which is
/// still saying it is on the screen, and removes it itself a few seconds later if it was
/// not taken (`KeyDictation.longestSentence`). `longestWait` is what is left when neither
/// program comes back to do that.
///
/// **A sentence that cannot be removed is not handed over** (`Taken.stuck`). "Once" is
/// kept by removing the file, and a keyboard that may read the folder and not write to it
/// would otherwise type the same sentence at every press for ten minutes.
///
/// A value with no state of its own: the folder is the state, because two programs use it.
/// Every function is safe to call from either, in any order; a file that is missing,
/// half-written or not a sentence reads as nothing waiting.
public struct HandoffStore: Sendable {

    public static let fileName = "handoff.json"
    /// How long a sentence may lie in the folder at all. It is typed within a few seconds
    /// of being said or not typed, so this is not a time anybody waits: it is how old a
    /// sentence that both programs lost track of can be before whoever looks next throws
    /// it away. It was ten minutes while a person carried a sentence to the keyboard by
    /// hand, with a button in the app and a key to paste it; both are gone.
    public static let longestWait: TimeInterval = 30

    public let directory: URL

    public init(directory: URL) {
        self.directory = directory
    }

    public var file: URL { directory.appendingPathComponent(Self.fileName) }

    /// What taking found.
    public enum Taken: Equatable, Sendable {
        /// The sentence, which is no longer on the disk.
        case sentence(Handoff)
        case nothing
        /// A sentence is waiting and could not be removed, so it was not handed over.
        case stuck

        public var sentence: Handoff? {
            if case .sentence(let handoff) = self { handoff } else { nil }
        }
    }

    /// Leaves a sentence for the keyboard, in place of whatever was waiting.
    ///
    /// Text that is empty or only spaces is not a sentence: nothing is left, and what was
    /// waiting stays.
    ///
    /// - Parameter press: the press of the keyboard's key that it answers.
    @discardableResult
    public func leave(_ text: String, answering press: UUID? = nil, at date: Date = Date())
        throws -> Handoff?
    {
        guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return nil }
        let handoff = Handoff(date: date, text: text, answers: press)
        let manager = FileManager.default
        if !manager.fileExists(atPath: directory.path) {
            try manager.createDirectory(
                at: directory, withIntermediateDirectories: true,
                attributes: [.posixPermissions: 0o700])
        }
        // Whole or not at all, so the keyboard never reads half a sentence; and locked
        // while the phone is, which costs nothing here: the app writes it for a keyboard
        // that said a moment ago it is on the screen, and a keyboard is only ever on the
        // screen of a phone that is unlocked. If the phone locks in that moment the write
        // is refused, and the sentence stays in the app.
        try Self.encoder.encode(handoff).write(
            to: file, options: [.atomic, .completeFileProtection])
        try? manager.setAttributes([.posixPermissions: 0o600], ofItemAtPath: file.path)
        return handoff
    }

    /// What is waiting, left where it is. A sentence that has waited too long, or a file
    /// that is not one, is removed and nothing is returned.
    ///
    /// A file that cannot be opened is not called rubbish: it may be one the system is
    /// keeping locked, with a sentence in it that can be read in a moment. It is left,
    /// until by its own date it has waited too long, and then it goes unread like any
    /// other.
    public func waiting(at date: Date = Date()) -> Handoff? {
        guard let data = try? Data(contentsOf: file) else {
            let written =
                (try? FileManager.default.attributesOfItem(atPath: file.path))?[.modificationDate]
                as? Date
            if let written, date.timeIntervalSince(written) > Self.longestWait { clear() }
            return nil
        }
        guard let handoff = try? Self.decoder.decode(Handoff.self, from: data),
            Self.isFresh(handoff, at: date)
        else {
            clear()
            return nil
        }
        return handoff
    }

    /// Takes the sentence: it is removed and then returned, so that it is typed once.
    /// One that will not be removed is not returned.
    public func take(at date: Date = Date()) -> Taken {
        guard let handoff = waiting(at: date) else { return .nothing }
        guard clear() else { return .stuck }
        return .sentence(handoff)
    }

    /// Removes whatever is waiting.
    ///
    /// - Returns: whether nothing is waiting now. The other program having removed it
    ///   first is the same answer.
    @discardableResult
    public func clear() -> Bool {
        do {
            try FileManager.default.removeItem(at: file)
            return true
        } catch {
            return !FileManager.default.fileExists(atPath: file.path)
        }
    }

    /// A sentence dated in the future is not fresh either: a clock that was wrong is no
    /// reason to keep one for longer than was meant.
    static func isFresh(_ handoff: Handoff, at date: Date) -> Bool {
        let waited = date.timeIntervalSince(handoff.date)
        return waited >= -1 && waited <= longestWait
    }

    // Dates as the system keeps them, to the last digit, as `HistoryStore` does and for
    // the reason found there: a date cut to the second is not the date that was written.
    private static let encoder: JSONEncoder = {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .deferredToDate
        return encoder
    }()

    private static let decoder: JSONDecoder = {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .deferredToDate
        return decoder
    }()
}

/// The folder the app and its keyboard share, which the system makes for an app group.
public enum SharedContainer {

    /// The key in each program's Info.plist that names the group. It is there, and not
    /// written in code, because the group's name follows the bundle identifier, which is
    /// set when the app is built.
    public static let groupKey = "SayingTypeAppGroup"

    public static func group(in bundle: Bundle = .main) -> String? {
        let name = bundle.object(forInfoDictionaryKey: groupKey) as? String
        return name.flatMap { $0.isEmpty ? nil : $0 }
    }

    /// Nil when the program was built without the group, or the system will not give it:
    /// a keyboard without Full Access is one such program on some systems.
    public static func directory(in bundle: Bundle = .main) -> URL? {
        guard let group = group(in: bundle) else { return nil }
        return FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: group)?
            .appendingPathComponent("handoff", isDirectory: true)
    }
}
