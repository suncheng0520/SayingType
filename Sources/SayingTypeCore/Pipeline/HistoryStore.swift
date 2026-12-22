import Foundation

/// One dictated sentence as it is kept on disk, once a person has asked for that.
///
/// What was typed and what the engine wrote, with what each layer did, and which engine,
/// mode and profile did it: enough to show the sentence again in the history window, and
/// to count what a person says and what is done to it. No audio, and not the application
/// it was typed into.
public struct KeptSentence: Codable, Sendable, Equatable {
    /// The format of a line, for whoever reads one written by another version.
    public var version = 1
    /// Seconds since the start of 2001, as the system keeps a date, to the last digit: see
    /// `HistoryStore.encoder`.
    public var date: Date
    /// What was typed, or put on the clipboard when it could not be.
    public var text: String
    /// What the engine wrote, before anything was done to it.
    public var recognised: String
    public var reachedCursor: Bool
    public var engine: String
    public var mode: String
    public var profile: String
    /// The text with what each layer did to it. Nil in a line that does not have it.
    public var result: AnnotatedText?

    public init(
        date: Date, text: String, recognised: String, reachedCursor: Bool, engine: String,
        mode: String, profile: String, result: AnnotatedText?
    ) {
        self.date = date
        self.text = text
        self.recognised = recognised
        self.reachedCursor = reachedCursor
        self.engine = engine
        self.mode = mode
        self.profile = profile
        self.result = result
    }
}

/// The sentences a person has asked to keep, in one file of their own.
///
/// **Nothing calls this unless a person has switched keeping on.** What is dictated is as
/// private as anything typed, so writing it to disk is a setting to ask for and never a
/// default; this type only does what it is told, and whoever tells it is the one that
/// knows the setting.
///
/// The file is lines of JSON, one sentence each, appended: a line that cannot be read
/// costs that sentence and no other, and nothing already written is rewritten to add one.
/// It is readable by its owner alone, in a folder that is too. It holds the newest
/// `capacity` sentences and no more than `byteCapacity`: once either is passed by a tenth,
/// the oldest are let go in one rewrite. A line keeps every edit made to its sentence, so
/// it is larger than the text: 2.4 KB for a sentence of 31 characters through an engine
/// that writes Simplified, most of it the conversion; a long dictation far more.
///
/// Appending and reading happen on a queue of its own, so that keeping a sentence costs
/// the main thread nothing a person could notice. The static functions are the same work
/// done where they are called, for the command line and the tests.
public final class HistoryStore: @unchecked Sendable {

    public static let fileName = "history.jsonl"
    /// The most sentences kept. At a heavy hundred a day, more than half a year.
    public static let capacity = 20_000
    /// The most kept on disk, whatever the count: long dictations are tens of kilobytes.
    public static let byteCapacity = 50 * 1024 * 1024

    /// How much is kept.
    public struct Summary: Sendable, Equatable {
        public var sentences: Int
        public var bytes: Int

        public init(sentences: Int, bytes: Int) {
            self.sentences = sentences
            self.bytes = bytes
        }

        public static let none = Summary(sentences: 0, bytes: 0)
    }

    /// What was found in the file.
    public struct Reading: Sendable, Equatable {
        /// Oldest first.
        public var sentences: [KeptSentence] = []
        /// Lines that are there and could not be read, each a sentence lost.
        public var unreadableLines = 0
        /// Set when the file could not be read at all, or had lines that could not.
        public var problem: PersonalFileProblem?
        public var summary = Summary.none

        public init() {}
    }

    public let directory: URL
    public let capacity: Int
    public let byteCapacity: Int
    public var file: URL { directory.appendingPathComponent(Self.fileName) }

    private let queue = DispatchQueue(label: "dev.sayingtype.history", qos: .utility)
    /// How many lines the file has, once counted. Touched only on `queue`.
    private var lines: Int?

    public init(
        directory: URL, capacity: Int = HistoryStore.capacity,
        byteCapacity: Int = HistoryStore.byteCapacity
    ) {
        self.directory = directory
        self.capacity = max(1, capacity)
        self.byteCapacity = max(1, byteCapacity)
    }

    // MARK: - On the store's queue

    /// Adds a sentence to the end of the file, and says how much is kept after it.
    public func keep(
        _ sentence: KeptSentence,
        then done: @escaping @Sendable (Result<Summary, any Error>) -> Void = { _ in }
    ) {
        queue.async { [self] in
            done(
                Result {
                    let counted = try lines ?? Self.lineCount(of: file)
                    var summary = try Self.append(sentence, to: file)
                    summary.sentences = counted + 1
                    if summary.sentences > capacity + capacity / 10
                        || summary.bytes > byteCapacity + byteCapacity / 10
                    {
                        summary = try Self.trim(file, to: capacity, bytes: byteCapacity)
                    }
                    lines = summary.sentences
                    return summary
                })
        }
    }

    /// Reads the newest sentences, or all of them.
    public func read(
        newest limit: Int? = nil, then done: @escaping @Sendable (Reading) -> Void
    ) {
        queue.async { [self] in
            let reading = Self.read(file, newest: limit)
            if reading.problem == nil || reading.unreadableLines > 0 {
                lines = reading.summary.sentences
            }
            done(reading)
        }
    }

    /// Deletes every sentence kept.
    public func deleteAll(then done: @escaping @Sendable ((any Error)?) -> Void = { _ in }) {
        queue.async { [self] in
            do {
                try Self.delete(file)
                lines = 0
                done(nil)
            } catch {
                lines = nil
                done(error)
            }
        }
    }

    /// Waits until everything asked of the queue so far is done. For tests.
    public func waitUntilDone() {
        queue.sync {}
    }

    // MARK: - Where they are called

    /// Appends one line, making the folder and the file, readable by their owner alone,
    /// if they are not there. Returns the size of the file after; the count of sentences
    /// is the caller's to keep.
    @discardableResult
    public static func append(_ sentence: KeptSentence, to file: URL) throws -> Summary {
        var line = try encoder.encode(sentence)
        line.append(0x0A)
        let manager = FileManager.default
        let folder = file.deletingLastPathComponent()
        if !manager.fileExists(atPath: folder.path) {
            try manager.createDirectory(
                at: folder, withIntermediateDirectories: true,
                attributes: [.posixPermissions: 0o700])
        }
        if !manager.fileExists(atPath: file.path) {
            guard
                manager.createFile(
                    atPath: file.path, contents: nil, attributes: [.posixPermissions: 0o600])
            else { throw CocoaError(.fileWriteUnknown, userInfo: [NSFilePathErrorKey: file.path]) }
        }
        let handle = try FileHandle(forWritingTo: file)
        defer { try? handle.close() }
        let end = try handle.seekToEnd()
        try handle.write(contentsOf: line)
        return Summary(sentences: 0, bytes: Int(end) + line.count)
    }

    /// Reads the file. A file that is not there is no problem: nothing has been kept.
    ///
    /// - Parameter limit: how many of the newest to decode, or nil for all. Every line
    ///   is counted either way.
    public static func read(_ file: URL, newest limit: Int? = nil) -> Reading {
        var reading = Reading()
        guard FileManager.default.fileExists(atPath: file.path) else { return reading }
        let data: Data
        do {
            data = try Data(contentsOf: file)
        } catch {
            reading.problem = PersonalFileProblem(
                kind: .history, file: file.lastPathComponent,
                detail: "it could not be read: \(error.localizedDescription)")
            return reading
        }
        let lines = data.split(separator: 0x0A, omittingEmptySubsequences: true)
        reading.summary = Summary(sentences: lines.count, bytes: data.count)
        let wanted = limit.map { lines.suffix(max(0, $0)) } ?? lines[...]
        for line in wanted {
            if let sentence = try? decoder.decode(KeptSentence.self, from: line) {
                reading.sentences.append(sentence)
            } else {
                reading.unreadableLines += 1
            }
        }
        if reading.unreadableLines > 0 {
            reading.problem = PersonalFileProblem(
                kind: .history, file: file.lastPathComponent,
                detail:
                    "\(reading.unreadableLines) of its lines could not be read and were left out")
        }
        return reading
    }

    /// Keeps the newest sentences, as many as `capacity` and `bytes` allow, and lets the
    /// rest go, in one rewrite that replaces the file whole or not at all.
    @discardableResult
    public static func trim(_ file: URL, to capacity: Int, bytes: Int = .max) throws -> Summary {
        let data = try Data(contentsOf: file)
        let lines = data.split(separator: 0x0A, omittingEmptySubsequences: true)
        var count = 0
        var size = 0
        for line in lines.reversed() {
            guard count < capacity, size + line.count + 1 <= bytes else { break }
            count += 1
            size += line.count + 1
        }
        guard count < lines.count else {
            return Summary(sentences: lines.count, bytes: data.count)
        }
        var kept = Data()
        for line in lines.suffix(count) {
            kept.append(contentsOf: line)
            kept.append(0x0A)
        }
        let manager = FileManager.default
        let temporary = file.deletingLastPathComponent()
            .appendingPathComponent(".\(fileName).\(UUID().uuidString)")
        guard
            manager.createFile(
                atPath: temporary.path, contents: kept, attributes: [.posixPermissions: 0o600])
        else {
            throw CocoaError(.fileWriteUnknown, userInfo: [NSFilePathErrorKey: temporary.path])
        }
        _ = try manager.replaceItemAt(file, withItemAt: temporary)
        return Summary(sentences: count, bytes: kept.count)
    }

    /// Deletes the file, and the folder if nothing else is in it.
    public static func delete(_ file: URL) throws {
        let manager = FileManager.default
        if manager.fileExists(atPath: file.path) { try manager.removeItem(at: file) }
        let folder = file.deletingLastPathComponent()
        if (try? manager.contentsOfDirectory(atPath: folder.path))?.isEmpty == true {
            try? manager.removeItem(at: folder)
        }
    }

    /// How many lines the file has, counted without reading what is in them.
    static func lineCount(of file: URL) throws -> Int {
        guard FileManager.default.fileExists(atPath: file.path) else { return 0 }
        let data = try Data(contentsOf: file, options: .mappedIfSafe)
        return data.split(separator: 0x0A, omittingEmptySubsequences: true).count
    }

    /// Dates are written as the system keeps them, a number of seconds since 2001, and
    /// not as ISO 8601, which keeps whole seconds or at best milliseconds. A date read back
    /// has to be the date that was written: `DictationHistory.restore` knows a sentence it
    /// already has by its date, and one read back a fraction of a second earlier was put
    /// in the list a second time.
    private static var encoder: JSONEncoder {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .deferredToDate
        encoder.outputFormatting = [.withoutEscapingSlashes]
        return encoder
    }

    private static var decoder: JSONDecoder {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .deferredToDate
        return decoder
    }
}
