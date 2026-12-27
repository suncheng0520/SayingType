import CryptoKit
import Foundation
import SayingTypeCore
import Testing

@testable import Qwen3ASREngine

/// A model's files held to a table: what a glance says, what reading them finds, what
/// is written down, and what deleting takes.
///
/// The files and the table are invented here and are a few bytes each. No model is
/// needed, nothing is loaded and nothing is asked of the network.
@Suite("A model's files, held to their sizes and fingerprints")
struct ModelFilesTests {

    private let root: URL
    private let folder: URL
    /// What each file holds when it is right.
    private let contents: [(name: String, text: String)] = [
        ("config.json", "{\"an\": \"invented configuration\"}"),
        ("vocab.json", "{\"a\": 1, \"b\": 2}"),
        ("model.safetensors", String(repeating: "weights ", count: 400)),
    ]

    init() {
        root = FileManager.default.temporaryDirectory
            .appendingPathComponent("sayingtype-modelfiles-\(UUID().uuidString)", isDirectory: true)
        folder =
            root
            .appendingPathComponent("models/mlx-community/Invented-Model", isDirectory: true)
    }

    private var files: ModelFiles {
        ModelFiles(
            folder: folder,
            files: contents.map {
                .init(name: $0.name, bytes: Int64($0.text.utf8.count), sha256: Self.digest($0.text))
            })
    }

    private static func digest(_ text: String) -> String {
        SHA256.hash(data: Data(text.utf8)).map { String(format: "%02x", $0) }.joined()
    }

    /// Writes the files as they should be, less the ones named.
    private func put(except missing: Set<String> = []) throws {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        for file in contents where !missing.contains(file.name) {
            try Data(file.text.utf8).write(to: folder.appendingPathComponent(file.name))
        }
    }

    private func write(_ text: String, to name: String) throws {
        try Data(text.utf8).write(to: folder.appendingPathComponent(name))
    }

    private var hasRecord: Bool { FileManager.default.fileExists(atPath: files.record.path) }

    private func inside(_ url: URL) -> [String] {
        ((try? FileManager.default.contentsOfDirectory(atPath: url.path)) ?? []).sorted()
    }

    private func tidy() { try? FileManager.default.removeItem(at: root) }

    // MARK: - Nothing there, or not all of it

    @Test("no folder, or a folder with nothing in it: nothing, and nothing to delete")
    func nothing() throws {
        defer { tidy() }
        #expect(files.glance() == .nothing)
        #expect(files.check() == .nothing)
        #expect(!files.holdsAnything)
        try files.makeFolder()
        #expect(FileManager.default.fileExists(atPath: folder.path))
        #expect(files.glance() == .nothing)
        #expect(files.check() == .nothing)
        #expect(!files.holdsAnything)
        #expect(!hasRecord)
    }

    @Test("a file missing: said by name, at a glance and when read, and nothing written down")
    func missing() throws {
        defer { tidy() }
        try put(except: ["vocab.json"])
        #expect(files.glance() == .faulty(.missing("vocab.json")))
        #expect(files.check() == .faulty(.missing("vocab.json")))
        #expect(files.holdsAnything)
        #expect(!hasRecord)
    }

    @Test("a file cut short: said by name, and not one byte of any file is read")
    func short() throws {
        defer { tidy() }
        try put()
        try write(String(contents[2].text.dropLast(100)), to: "model.safetensors")
        #expect(files.glance() == .faulty(.wrongSize("model.safetensors")))
        var asked = 0
        let verdict = files.check {
            asked += 1
            return false
        }
        #expect(verdict == .faulty(.wrongSize("model.safetensors")))
        // It is asked before each megabyte that is read: never, here.
        #expect(asked == 0)
        #expect(!hasRecord)
    }

    @Test("a folder where a file should be is a file that is missing")
    func folderForAFile() throws {
        defer { tidy() }
        try put(except: ["config.json"])
        try FileManager.default.createDirectory(
            at: folder.appendingPathComponent("config.json"), withIntermediateDirectories: true)
        #expect(files.glance() == .faulty(.missing("config.json")))
        #expect(files.check() == .faulty(.missing("config.json")))
    }

    // MARK: - All there

    @Test("all at their sizes: unread until read, then whole, and written down beside the folder")
    func whole() throws {
        defer { tidy() }
        try put()
        #expect(files.glance() == .unread)
        #expect(files.check() == .whole)
        #expect(files.glance() == .whole)
        // Beside the folder, not in it: a copy made onto the folder cannot bring one.
        #expect(inside(folder) == contents.map(\.name).sorted())
        #expect(inside(folder.deletingLastPathComponent()).contains("Invented-Model.checked.json"))
        #expect(files.holdsAnything)
    }

    @Test("the right size and the wrong contents: found by reading, and remembered")
    func wrongContent() throws {
        defer { tidy() }
        try put()
        try write(String(contents[1].text.reversed()), to: "vocab.json")
        try date("vocab.json", Self.original)
        #expect(files.glance() == .unread)
        #expect(files.check() == .faulty(.wrongContent("vocab.json")))
        // Not read again to be told the same.
        #expect(files.glance() == .faulty(.wrongContent("vocab.json")))
        // Put right, it is read again, though the copy carries the date the wrong one
        // had: a tool that copies may give it the original's.
        try write(contents[1].text, to: "vocab.json")
        try date("vocab.json", Self.original)
        #expect(files.glance() == .unread)
        #expect(files.check() == .whole)
        #expect(files.glance() == .whole)
    }

    /// A whole second, so that a file given it twice carries the same date to the digit.
    private static let original = Date(timeIntervalSince1970: 1_700_000_000)

    /// Gives a file a date to carry, as a tool that copies does.
    private func date(_ name: String, _ date: Date) throws {
        try FileManager.default.setAttributes(
            [.modificationDate: date], ofItemAtPath: folder.appendingPathComponent(name).path)
    }

    @Test("written again after it was read, the same bytes or not: unread again")
    func writtenAgain() throws {
        defer { tidy() }
        try put()
        #expect(files.check() == .whole)
        try write(contents[2].text, to: "model.safetensors")
        #expect(files.glance() == .unread)
        #expect(files.check() == .whole)
        #expect(files.glance() == .whole)
    }

    @Test("written while it was being read: nothing is known and nothing is written down")
    func writtenMeanwhile() throws {
        defer { tidy() }
        try put()
        var asked = 0
        let verdict = files.check {
            asked += 1
            if asked == 1 {
                // The copy is still arriving: the same length, written a moment later.
                try? write(String(contents[0].text.reversed()), to: "config.json")
            }
            return false
        }
        #expect(verdict == .changedMeanwhile)
        #expect(!hasRecord)
        #expect(files.glance() == .unread)
    }

    @Test("cut off in the middle: no verdict, nothing written down, and it begins again")
    func cancelled() throws {
        defer { tidy() }
        try put()
        var asked = 0
        let verdict = files.check {
            asked += 1
            return asked > 1
        }
        #expect(verdict == nil)
        #expect(!hasRecord)
        #expect(files.glance() == .unread)
        #expect(files.check() == .whole)
    }

    // MARK: - What was written down

    @Test("what was written down and cannot be read is nothing written down")
    func junkRecord() throws {
        defer { tidy() }
        try put()
        try Data("not json".utf8).write(to: files.record)
        #expect(files.glance() == .unread)
        #expect(files.check() == .whole)
        #expect(files.glance() == .whole)
    }

    @Test("it is what was found that is written down: a table that changes is believed at once")
    func tableChanges() throws {
        defer { tidy() }
        try put()
        #expect(files.check() == .whole)
        let stricter = ModelFiles(
            folder: folder,
            files: files.files.map {
                $0.name == "vocab.json"
                    ? .init(name: $0.name, bytes: $0.bytes, sha256: Self.digest("another file"))
                    : $0
            })
        #expect(stricter.glance() == .faulty(.wrongContent("vocab.json")))
    }

    @Test("a fingerprint in capitals in the table is the same fingerprint")
    func capitals() throws {
        defer { tidy() }
        try put()
        let shouting = ModelFiles(
            folder: folder,
            files: files.files.map {
                .init(name: $0.name, bytes: $0.bytes, sha256: $0.sha256.uppercased())
            })
        #expect(shouting.check() == .whole)
        #expect(shouting.glance() == .whole)
    }

    // MARK: - Deleting

    @Test("deleting takes all that is in the folder and what was written down, and no more")
    func delete() throws {
        defer { tidy() }
        try put()
        #expect(files.check() == .whole)
        // What a copy that broke off, or anything else, may have left.
        try write("half", to: "model.safetensors.partial")
        try FileManager.default.createDirectory(
            at: folder.appendingPathComponent("left-behind/deeper"),
            withIntermediateDirectories: true)
        // And what is nobody's to delete: another model beside it, with its own record.
        let parent = folder.deletingLastPathComponent()
        let neighbour = parent.appendingPathComponent("Another-Model", isDirectory: true)
        try FileManager.default.createDirectory(at: neighbour, withIntermediateDirectories: true)
        try Data("kept".utf8).write(to: neighbour.appendingPathComponent("config.json"))
        try Data("{}".utf8).write(to: parent.appendingPathComponent("Another-Model.checked.json"))
        try Data("kept".utf8).write(to: root.appendingPathComponent("models/beside.txt"))

        try files.delete()

        #expect(inside(folder).isEmpty)
        #expect(FileManager.default.fileExists(atPath: folder.path))
        #expect(!hasRecord)
        #expect(!files.holdsAnything)
        #expect(files.glance() == .nothing)
        #expect(
            inside(parent) == ["Another-Model", "Another-Model.checked.json", "Invented-Model"])
        #expect(inside(neighbour) == ["config.json"])
        #expect(inside(root.appendingPathComponent("models")) == ["beside.txt", "mlx-community"])
    }

    @Test("what deleting would give back is all that is in the folder, however deep")
    func bytesHeld() throws {
        defer { tidy() }
        #expect(files.bytesHeld == 0)
        try put()
        #expect(files.bytesHeld == files.bytes)
        try write("half", to: "model.safetensors.partial")
        let deeper = folder.appendingPathComponent("left-behind/deeper", isDirectory: true)
        try FileManager.default.createDirectory(at: deeper, withIntermediateDirectories: true)
        try Data("123456".utf8).write(to: deeper.appendingPathComponent("more"))
        #expect(files.bytesHeld == files.bytes + 4 + 6)
        try files.delete()
        #expect(files.bytesHeld == 0)
    }

    @Test("deleting where there is nothing is no error")
    func deleteNothing() throws {
        defer { tidy() }
        try files.delete()
        #expect(!FileManager.default.fileExists(atPath: folder.path))
    }

    @Test("something written down and nothing in the folder is still something to delete")
    func recordAlone() throws {
        defer { tidy() }
        try put()
        #expect(files.check() == .whole)
        for name in contents.map(\.name) {
            try FileManager.default.removeItem(at: folder.appendingPathComponent(name))
        }
        #expect(files.glance() == .nothing)
        #expect(files.holdsAnything)
        try files.delete()
        #expect(!files.holdsAnything)
    }

    // MARK: - The engine's own tables

    @Test("the phone's model has a table: the five files a model needs, in its own folder")
    func phoneModelHasATable() throws {
        let store = ModelStore(root: root)
        let files = try #require(Qwen3ASREngine.files(of: Qwen3ASREngine.phoneModel, in: store))
        #expect(Set(files.names) == Set(Qwen3ASRModel.requiredFiles))
        // The one that takes seconds to read is read last: a small one that is wrong is
        // found first.
        #expect(files.names.last == "model.safetensors")
        #expect(files.bytes == 1_010_697_786)
        #expect(
            files.folder.path.hasSuffix("/models/mlx-community/Qwen3-ASR-0.6B-8bit"))
        #expect(
            files.record.path.hasSuffix("/models/mlx-community/Qwen3-ASR-0.6B-8bit.checked.json"))
        // Asking made nothing.
        #expect(!FileManager.default.fileExists(atPath: root.path))
    }

    @Test("the script that carries the model to a phone holds the files to the same table")
    func theScriptHasTheSameTable() throws {
        let script =
            URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Scripts/phone-model.sh")
        let text = try String(contentsOf: script, encoding: .utf8)
        let lines = text.split(separator: "\n", omittingEmptySubsequences: false).map(String.init)
        let begins = try #require(lines.firstIndex(of: "# table begins"))
        let ends = try #require(lines.firstIndex(of: "# table ends"))
        // Each row a fingerprint, a size and a name, in the order they are read.
        let rows = lines[(begins + 1)..<ends].map { line -> [String] in
            let bare = line.replacingOccurrences(of: "PUBLISHED=\"", with: "")
                .replacingOccurrences(of: "\"", with: "")
            return bare.split(separator: " ").map(String.init)
        }
        let published = try #require(Qwen3ASREngine.published[Qwen3ASREngine.phoneModel])
        #expect(rows == published.files.map { [$0.sha256, String($0.bytes), $0.name] })
        // And the commit they were published at, and where the phone app looks for them.
        let commit = published.source.lastPathComponent
        #expect(text.contains("as published at commit \(commit):"))
        #expect(lines.contains("MODEL=\"\(Qwen3ASREngine.phoneModel)\""))
        #expect(lines.contains("PLACE=\"models/\(Qwen3ASREngine.repository)/$MODEL\""))
        let files = try #require(
            Qwen3ASREngine.files(of: Qwen3ASREngine.phoneModel, in: ModelStore()))
        #expect(
            files.folder.path.hasSuffix(
                "/Library/Application Support/SayingType/models/models/"
                    + "\(Qwen3ASREngine.repository)/\(Qwen3ASREngine.phoneModel)"))
        #expect(
            lines.contains("REMOTE=\"Library/Application Support/SayingType/models/$PLACE\""))
        // No way in it to remove anything on a phone: the option is named only where
        // the file says why it is never passed.
        let passed = lines.filter {
            $0.contains("--remove-existing-content") && !$0.hasPrefix("#")
        }
        #expect(passed.isEmpty)
        #expect(!text.contains("device uninstall"))
    }

    @Test("a model the engine has no table for has no files to hold to one")
    func noTable() {
        #expect(Qwen3ASREngine.files(of: "Some-Local-Model", in: ModelStore(root: root)) == nil)
        #expect(Qwen3ASREngine.files(of: "qwen3-asr", in: ModelStore(root: root)) != nil)
    }
}
