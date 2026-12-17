import CryptoKit
import Foundation
import Testing

@testable import Qwen3ASREngine

/// The download, exercised against a folder on disk standing in for the server.
///
/// `file:` URLs go through the same `URLSession` download path as `https:` ones, so what
/// is checked here is everything except the network itself: what is fetched, what is
/// skipped, what is verified, and what is left behind when something goes wrong.
@Suite("Model download")
struct ModelDownloadTests {

    /// A pretend server and an empty destination, removed afterwards.
    private final class Sandbox {
        let server: URL
        let destination: URL

        init() throws {
            let root = FileManager.default.temporaryDirectory
                .appendingPathComponent(
                    "sayingtype-download-\(UUID().uuidString)", isDirectory: true)
            server = root.appendingPathComponent("server", isDirectory: true)
            destination = root.appendingPathComponent("models/somewhere/deep", isDirectory: true)
            try FileManager.default.createDirectory(at: server, withIntermediateDirectories: true)
        }

        deinit { try? FileManager.default.removeItem(at: server.deletingLastPathComponent()) }

        /// Puts a file on the server and returns the description a download would carry.
        func serve(_ name: String, _ content: String) throws -> ModelDownload.File {
            let data = Data(content.utf8)
            try data.write(to: server.appendingPathComponent(name))
            return .init(name: name, bytes: Int64(data.count), sha256: Self.digest(data))
        }

        func download(_ files: [ModelDownload.File]) -> ModelDownload {
            ModelDownload(source: server, files: files, destination: destination)
        }

        func downloaded(_ name: String) -> String? {
            try? String(contentsOf: destination.appendingPathComponent(name), encoding: .utf8)
        }

        var leftovers: [String] {
            ((try? FileManager.default.contentsOfDirectory(atPath: destination.path)) ?? [])
                .sorted()
        }

        static func digest(_ data: Data) -> String {
            SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
        }
    }

    private final class Progress: @unchecked Sendable {
        private let lock = NSLock()
        private var values: [Double] = []
        func record(_ value: Double) { lock.withLock { values.append(value) } }
        var all: [Double] { lock.withLock { values } }
    }

    @Test("every file is fetched into the destination, which is created if need be")
    func fetchesEverything() async throws {
        let sandbox = try Sandbox()
        let files = [
            try sandbox.serve("config.json", "{}"), try sandbox.serve("weights.bin", "0123456789"),
        ]
        let download = sandbox.download(files)
        #expect(!download.isComplete())

        try await download.run { _ in }

        #expect(sandbox.downloaded("config.json") == "{}")
        #expect(sandbox.downloaded("weights.bin") == "0123456789")
        #expect(sandbox.leftovers == ["config.json", "weights.bin"])
        #expect(download.isComplete())
    }

    @Test("progress starts at nothing, ends at everything, and never goes backwards")
    func progressIsMonotonic() async throws {
        let sandbox = try Sandbox()
        let files = [
            try sandbox.serve("a", String(repeating: "a", count: 1000)),
            try sandbox.serve("b", String(repeating: "b", count: 3000)),
        ]
        let progress = Progress()
        try await sandbox.download(files).run { progress.record($0) }

        let seen = progress.all
        #expect(seen.first == 0)
        #expect(seen.last == 1)
        #expect(seen == seen.sorted())
        #expect(seen.allSatisfy { (0...1).contains($0) })
        // The first file is a quarter of the bytes.
        #expect(seen.contains(0.25))
    }

    @Test("a file already there and correct is not fetched again")
    func skipsWhatIsAlreadyCorrect() async throws {
        let sandbox = try Sandbox()
        let kept = try sandbox.serve("kept.bin", "already here")
        let missing = try sandbox.serve("missing.bin", "to fetch")
        try FileManager.default.createDirectory(
            at: sandbox.destination, withIntermediateDirectories: true)
        try Data("already here".utf8).write(
            to: sandbox.destination.appendingPathComponent("kept.bin"))
        // Gone from the server: fetching it again would fail.
        try FileManager.default.removeItem(at: sandbox.server.appendingPathComponent("kept.bin"))

        try await sandbox.download([kept, missing]).run { _ in }

        #expect(sandbox.downloaded("kept.bin") == "already here")
        #expect(sandbox.downloaded("missing.bin") == "to fetch")
    }

    @Test("a file there but wrong is replaced")
    func replacesWhatIsWrong() async throws {
        let sandbox = try Sandbox()
        let file = try sandbox.serve("weights.bin", "the right content")
        try FileManager.default.createDirectory(
            at: sandbox.destination, withIntermediateDirectories: true)
        try Data("the wrong content".utf8)
            .write(to: sandbox.destination.appendingPathComponent("weights.bin"))

        try await sandbox.download([file]).run { _ in }

        #expect(sandbox.downloaded("weights.bin") == "the right content")
    }

    @Test("a file that arrives with different content is discarded, not kept")
    func rejectsDifferentContent() async throws {
        let sandbox = try Sandbox()
        let expected = try sandbox.serve("weights.bin", "what was fingerprinted")
        // Same length, different bytes: only the fingerprint can tell.
        try Data("what was substituted!!".utf8).write(
            to: sandbox.server.appendingPathComponent("weights.bin"))
        #expect(expected.bytes == 22)

        await #expect {
            try await sandbox.download([expected]).run { _ in }
        } throws: { error in
            "\(error)".contains("weights.bin") && "\(error)".contains("not the file expected")
        }
        #expect(sandbox.leftovers.isEmpty)
    }

    @Test("a file that arrives the wrong size is discarded")
    func rejectsDifferentSize() async throws {
        let sandbox = try Sandbox()
        let expected = try sandbox.serve("weights.bin", "the whole file")
        try Data("the who".utf8).write(to: sandbox.server.appendingPathComponent("weights.bin"))

        await #expect(throws: ModelDownload.DownloadError.self) {
            try await sandbox.download([expected]).run { _ in }
        }
        #expect(sandbox.leftovers.isEmpty)
    }

    @Test("a file the server does not have is an error that names it")
    func missingOnServer() async throws {
        let sandbox = try Sandbox()
        let absent = ModelDownload.File(
            name: "absent.bin", bytes: 4, sha256: String(repeating: "0", count: 64))

        await #expect {
            try await sandbox.download([absent]).run { _ in }
        } throws: { error in
            "\(error)".contains("absent.bin")
        }
        #expect(sandbox.leftovers.isEmpty)
    }

    @Test("a failure part-way keeps the files that had already arrived")
    func keepsWhatArrivedBeforeAFailure() async throws {
        let sandbox = try Sandbox()
        let first = try sandbox.serve("first.bin", "arrived")
        let absent = ModelDownload.File(
            name: "absent.bin", bytes: 4, sha256: String(repeating: "0", count: 64))
        let download = sandbox.download([first, absent])

        await #expect(throws: ModelDownload.DownloadError.self) {
            try await download.run { _ in }
        }
        #expect(sandbox.leftovers == ["first.bin"])
        #expect(!download.isComplete())
    }

    @Test("completeness is judged by size, so a truncated file does not pass")
    func completenessNeedsFullSizes() async throws {
        let sandbox = try Sandbox()
        let file = try sandbox.serve("weights.bin", "the whole file")
        let download = sandbox.download([file])
        try FileManager.default.createDirectory(
            at: sandbox.destination, withIntermediateDirectories: true)
        try Data("the who".utf8).write(
            to: sandbox.destination.appendingPathComponent("weights.bin"))
        #expect(!download.isComplete())
        try Data("the whole file".utf8).write(
            to: sandbox.destination.appendingPathComponent("weights.bin"))
        #expect(download.isComplete())
    }

    @Test("the fingerprint of a file is its SHA-256 in lowercase hexadecimal")
    func fingerprint() throws {
        let sandbox = try Sandbox()
        let url = sandbox.server.appendingPathComponent("abc")
        try Data("abc".utf8).write(to: url)
        #expect(
            ModelDownload.sha256(of: url)
                == "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad")
        #expect(ModelDownload.sha256(of: sandbox.server.appendingPathComponent("nothing")) == nil)
    }

    @Test("a fingerprint written in capitals still matches")
    func fingerprintCaseIsIgnored() throws {
        let sandbox = try Sandbox()
        let url = sandbox.server.appendingPathComponent("abc")
        try Data("abc".utf8).write(to: url)
        let upper = ModelDownload.File(
            name: "abc", bytes: 3,
            sha256: "BA7816BF8F01CFEA414140DE5DAE2223B00361A396177A9CB410FF61F20015AD")
        #expect(ModelDownload.matches(url, upper))
    }
}
