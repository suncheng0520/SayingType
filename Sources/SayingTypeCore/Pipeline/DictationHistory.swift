import Foundation

/// What was dictated since the app was opened, newest first, so that a sentence can be
/// fetched again and what was done to it can be read.
///
/// Insertion at the cursor can fail, and when it does the text must not be lost. The panel
/// that shows each result is only on screen for a moment, by request, because a panel that
/// stays is in the way of the window being typed into. This is what makes the moment
/// enough: anything said in this session is still in the menu.
///
/// Kept in memory and never written to disk. What a person dictates is as private as
/// anything they type, and a file of it would outlive the reason for keeping it. So the
/// history ends when the app quits. Keeping it longer is a setting somebody has to ask
/// for, not a default.
public struct DictationHistory: Sendable, Equatable {

    public struct Entry: Sendable, Equatable, Identifiable {
        /// Counts up from one and is never reused, so a menu item built a moment ago
        /// still names the same sentence after others have been added.
        public let id: Int
        public let text: String
        public let date: Date
        /// False when the text went to the clipboard because it could not be typed.
        public let reachedCursor: Bool
        /// What the engine wrote, before anything was done to it. Empty when not known.
        public let recognised: String
        /// The text with what each layer did to it, for showing what changed. Nil when
        /// only the text was kept.
        public let result: AnnotatedText?
    }

    public let capacity: Int
    /// Newest first.
    public private(set) var entries: [Entry] = []
    private var nextID = 1

    /// How many a menu lists. The rest are in the window.
    public static let menuLength = 20

    public init(capacity: Int = 100) {
        self.capacity = max(1, capacity)
    }

    /// Remembers a result. Text that is empty, or only spaces, is not one.
    public mutating func add(
        _ text: String, at date: Date, reachedCursor: Bool, recognised: String = "",
        result: AnnotatedText? = nil
    ) {
        guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
        entries.insert(
            Entry(
                id: nextID, text: text, date: date, reachedCursor: reachedCursor,
                recognised: recognised, result: result), at: 0)
        nextID += 1
        if entries.count > capacity { entries.removeLast(entries.count - capacity) }
    }

    public func entry(id: Int) -> Entry? {
        entries.first { $0.id == id }
    }

    public mutating func clear() {
        entries.removeAll()
    }

    /// The start of `text` that fits in `columns`, with a mark after it when the rest had
    /// to go, for a line in a menu.
    ///
    /// The start, where `LivePreview.ending` keeps the end: a sentence is recognised in a
    /// list by how it begins. Columns are counted the same way, two for a Han character
    /// and one for a Latin letter, and line breaks become spaces.
    public static func beginning(of text: String, columns: Int) -> String {
        let flat = String(text.map { $0.isNewline ? " " : $0 })
            .trimmingCharacters(in: .whitespaces)
        guard columns > 0 else { return "" }
        let width = flat.reduce(0) { $0 + LivePreview.columns(of: $1) }
        guard width > columns else { return flat }

        // Two columns are kept back for the mark.
        var room = columns - 2
        var kept = ""
        for character in flat {
            let needed = LivePreview.columns(of: character)
            guard needed <= room else { break }
            room -= needed
            kept.append(character)
        }
        return kept.trimmingCharacters(in: .whitespaces) + "…"
    }
}
