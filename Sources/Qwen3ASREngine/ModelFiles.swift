import Foundation

/// The files of one model in the models folder, held to the sizes and fingerprints the
/// engine knows them by, whoever put them there.
///
/// A download checks each file as it lands. Files that came another way, copied over a
/// cable, were checked by nobody, and a copy that broke off leaves a file with the right
/// name and half its length: handed to MLX as weights, that is the app's end. So before
/// a model that was not downloaded is offered to anybody, its files are looked at here.
///
/// **Sizes are not contents.** A file of the right length can be the wrong file, or one
/// whose middle was never written. So the contents are read once and fingerprinted,
/// which for a gigabyte takes seconds, and what was found is written down beside the
/// folder, in `<model>.checked.json`: for each file its size, when it was last changed,
/// and the fingerprint it had. After that a glance is five questions about sizes and
/// dates. A file written again has a new date, and is read again.
///
/// **The date is the disk's own, of the last change to the file, and not the one a file
/// carries.** A tool that copies may give its copy the date of the original, and then a
/// file found wrong and copied again, right this time, would look like the wrong one.
/// Nothing can set the disk's own. It moves for less than a write too, and then the
/// files are read once more for nothing.
///
/// **What is written down is what was found, not a verdict.** The table is asked each
/// time, so a file found wrong stays wrong without being read again, and a table that
/// changes is believed at once.
///
/// Nothing here loads a model, starts MLX or asks anything of the network, and nothing
/// is deleted unless `delete` is called.
public struct ModelFiles: Sendable {

    /// What is wrong, and with which file. A model's file names are the publisher's, the
    /// same on every phone, so one can be said in a log.
    public enum Fault: Equatable, Sendable {
        case missing(String)
        case wrongSize(String)
        case wrongContent(String)

        /// The file it is about.
        public var file: String {
            switch self {
            case .missing(let name), .wrongSize(let name), .wrongContent(let name): name
            }
        }

        /// A file is not all there, which the same copy made again may mend, as against
        /// one that is all there and is not the file expected.
        public var isIncomplete: Bool {
            if case .wrongContent = self { return false }
            return true
        }
    }

    /// What can be said without reading a file's contents.
    public enum Glance: Equatable, Sendable {
        /// No folder, or nothing in it.
        case nothing
        /// A file is missing or is not its size; or all are their sizes and one was read
        /// and found to be another file.
        case faulty(Fault)
        /// Every file is there at its size, and what they hold has not been read since
        /// they were last written.
        case unread
        /// Every file is there at its size, and was read and found right since it was
        /// last written.
        case whole
    }

    /// What reading the files found.
    public enum Verdict: Equatable, Sendable {
        case nothing
        case faulty(Fault)
        case whole
        /// A file was written while it was being read: nothing is known, and nothing was
        /// written down.
        case changedMeanwhile
    }

    /// Where the model's files are.
    public let folder: URL
    let files: [ModelDownload.File]

    /// What a file looked like when it was read.
    private struct Seen: Codable, Equatable {
        let name: String
        let bytes: Int64
        /// When the disk last changed anything of the file, in nanoseconds since 1970.
        let changed: Int64
        let sha256: String
    }

    private struct Record: Codable {
        let files: [Seen]
    }

    /// What was found when the files were last read. Beside the folder and not in it, so
    /// that a copy made onto the folder cannot bring one along.
    var record: URL {
        folder.deletingLastPathComponent()
            .appendingPathComponent(folder.lastPathComponent + ".checked.json")
    }

    /// The names of the files, in the order they are read: the largest last.
    public var names: [String] { files.map(\.name) }

    /// What the files come to, in bytes.
    public var bytes: Int64 { files.reduce(0) { $0 + $1.bytes } }

    // MARK: - Looking

    /// Whether anything is in the model's folder, a model's file or not, or anything was
    /// written down about it: whether there is something to delete.
    public var holdsAnything: Bool {
        let inside = (try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []
        return !inside.isEmpty || FileManager.default.fileExists(atPath: record.path)
    }

    /// How much room deleting would give back, in bytes: everything in the model's
    /// folder, however deep, a model's file or not.
    public var bytesHeld: Int64 {
        let keys: [URLResourceKey] = [.isRegularFileKey, .fileSizeKey]
        guard
            let inside = FileManager.default.enumerator(
                at: folder, includingPropertiesForKeys: keys)
        else { return 0 }
        var total: Int64 = 0
        for case let url as URL in inside {
            guard let values = try? url.resourceValues(forKeys: Set(keys)),
                values.isRegularFile == true
            else { continue }
            total += Int64(values.fileSize ?? 0)
        }
        return total
    }

    /// What is there, by names, sizes and dates and by what was written down when the
    /// files were last read. Reads no file's contents.
    public func glance() -> Glance {
        let inside = (try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []
        guard !inside.isEmpty else { return .nothing }
        var now: [String: (bytes: Int64, changed: Int64)] = [:]
        for file in files {
            guard let seen = Self.look(at: folder.appendingPathComponent(file.name)) else {
                return .faulty(.missing(file.name))
            }
            guard seen.bytes == file.bytes else { return .faulty(.wrongSize(file.name)) }
            now[file.name] = seen
        }
        guard let found = recorded() else { return .unread }
        for file in files {
            guard let was = found[file.name], let current = now[file.name],
                was.bytes == current.bytes, was.changed == current.changed
            else { return .unread }
        }
        for file in files where found[file.name]?.sha256 != file.sha256.lowercased() {
            return .faulty(.wrongContent(file.name))
        }
        return .whole
    }

    /// Reads every file and holds it to its fingerprint, and writes down what was found.
    ///
    /// It takes as long as reading the model does, so it is for a thread of its own.
    /// The first file that is missing or not its size ends it with nothing read. What is
    /// written down is written only when every file was read and none was written
    /// meanwhile, so a check that was cut off leaves nothing, and begins again.
    ///
    /// - Parameter isCancelled: asked between one megabyte and the next.
    /// - Returns: what was found, or nil when it was cancelled.
    public func check(isCancelled: () -> Bool = { Task.isCancelled }) -> Verdict? {
        let inside = (try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []
        guard !inside.isEmpty else { return .nothing }
        var before: [Seen] = []
        for file in files {
            guard let seen = Self.look(at: folder.appendingPathComponent(file.name)) else {
                return .faulty(.missing(file.name))
            }
            guard seen.bytes == file.bytes else { return .faulty(.wrongSize(file.name)) }
            before.append(
                Seen(name: file.name, bytes: seen.bytes, changed: seen.changed, sha256: ""))
        }
        var found: [Seen] = []
        for seen in before {
            let url = folder.appendingPathComponent(seen.name)
            guard let digest = ModelDownload.sha256(of: url, isCancelled: isCancelled) else {
                // Cancelled, or it could not be read to its end: nothing is known.
                return isCancelled() ? nil : .changedMeanwhile
            }
            found.append(
                Seen(name: seen.name, bytes: seen.bytes, changed: seen.changed, sha256: digest))
        }
        // A file that was being written while it was read has a fingerprint that is
        // nobody's. Its date says so.
        for seen in before {
            guard let after = Self.look(at: folder.appendingPathComponent(seen.name)),
                after.bytes == seen.bytes, after.changed == seen.changed
            else { return .changedMeanwhile }
        }
        guard !isCancelled() else { return nil }
        if let data = try? JSONEncoder().encode(Record(files: found)) {
            try? data.write(to: record, options: .atomic)
        }
        for (file, seen) in zip(files, found) where seen.sha256 != file.sha256.lowercased() {
            return .faulty(.wrongContent(file.name))
        }
        return .whole
    }

    // MARK: - Making room, and giving it back

    /// Makes the model's folder, and the folders above it, if they are not there. A copy
    /// over a cable is made onto a folder that exists.
    public func makeFolder() throws {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    /// Removes everything in the model's folder, whatever it is, and what was written
    /// down about it. The folder stays, and nothing outside it is touched.
    public func delete() throws {
        let manager = FileManager.default
        let inside = (try? manager.contentsOfDirectory(atPath: folder.path)) ?? []
        var failure: (any Error)?
        for name in inside {
            do {
                try manager.removeItem(at: folder.appendingPathComponent(name))
            } catch {
                // The rest still goes: what can be given back is.
                failure = failure ?? error
            }
        }
        if manager.fileExists(atPath: record.path) {
            do { try manager.removeItem(at: record) } catch { failure = failure ?? error }
        }
        if let failure { throw failure }
    }

    // MARK: - Private

    private func recorded() -> [String: Seen]? {
        guard let data = try? Data(contentsOf: record),
            let record = try? JSONDecoder().decode(Record.self, from: data)
        else { return nil }
        return Dictionary(record.files.map { ($0.name, $0) }) { first, _ in first }
    }

    /// A file's size and when it was last changed, or nil when it is not there or is
    /// not a file.
    private static func look(at url: URL) -> (bytes: Int64, changed: Int64)? {
        var found = stat()
        guard lstat(url.path, &found) == 0, found.st_mode & S_IFMT == S_IFREG else { return nil }
        let changed = found.st_ctimespec
        return (
            Int64(found.st_size), Int64(changed.tv_sec) * 1_000_000_000 + Int64(changed.tv_nsec)
        )
    }
}
