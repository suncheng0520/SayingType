import Foundation
import SayingTypeCore
import Testing

@testable import Qwen3ASREngine

/// An engine made not to download asks nothing of the network, whatever it is asked for.
///
/// What is asked is seen by `Watch`, which takes every request over HTTPS made through the
/// shared session while one of these tests runs, counts it and refuses it. The first test
/// shows that it sees the engine's own way of fetching, on an address that leads nowhere,
/// since a watch that saw nothing would pass the others just as well.
///
/// One at a time, because the watch is one list for the whole process.
@Suite("Qwen3-ASR made not to download", .serialized)
struct NoDownloadTests {

    /// Every HTTPS request through the shared session, refused and written down.
    private final class Watch: URLProtocol, @unchecked Sendable {
        private static let lock = NSLock()
        nonisolated(unsafe) private static var seen: [URL] = []

        static var asked: [URL] { lock.withLock { seen } }
        static func forget() { lock.withLock { seen = [] } }

        override class func canInit(with request: URLRequest) -> Bool {
            request.url?.scheme == "https"
        }
        override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

        override func startLoading() {
            if let url = request.url { Self.lock.withLock { Self.seen.append(url) } }
            client?.urlProtocol(self, didFailWithError: URLError(.notConnectedToInternet))
        }
        override func stopLoading() {}
    }

    /// Runs `body` with the watch in place, and says what was asked of the network.
    private static func watching(_ body: () async throws -> Void) async rethrows -> [URL] {
        URLProtocol.registerClass(Watch.self)
        defer { URLProtocol.unregisterClass(Watch.self) }
        Watch.forget()
        try await body()
        return Watch.asked
    }

    private static func emptyFolder() -> URL {
        FileManager.default.temporaryDirectory
            .appendingPathComponent("sayingtype-nodownload-\(UUID().uuidString)", isDirectory: true)
    }

    /// A models folder with a model's five files in it, none of them a model's.
    private static func store(withJunkNamed model: String) throws -> (ModelStore, URL) {
        let root = emptyFolder()
        let store = ModelStore(root: root)
        let folder = store.folder(repository: Qwen3ASREngine.repository, variant: model)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        for file in Qwen3ASRModel.requiredFiles {
            try Data("{}".utf8).write(to: folder.appendingPathComponent(file))
        }
        return (store, root)
    }

    @Test("the watch sees a download: one that leads nowhere is asked for, and refused")
    func theWatchSees() async throws {
        let root = Self.emptyFolder()
        defer { try? FileManager.default.removeItem(at: root) }
        // `.invalid` is kept by RFC 2606 for names that never resolve.
        let source = try #require(URL(string: "https://nothing.invalid/model/"))
        let file = ModelDownload.File(
            name: "config.json", bytes: 2, sha256: String(repeating: "0", count: 64))
        let download = ModelDownload(source: source, files: [file], destination: root)
        let asked = await Self.watching {
            await #expect(throws: ModelDownload.DownloadError.self) {
                try await download.run { _ in }
            }
        }
        #expect(asked.map(\.absoluteString) == ["https://nothing.invalid/model/config.json"])
    }

    @Test("a model it knows how to fetch, and has not got, is not fetched")
    func publishedAndAbsent() async throws {
        let root = Self.emptyFolder()
        defer { try? FileManager.default.removeItem(at: root) }
        #expect(Qwen3ASREngine.published[Qwen3ASREngine.defaultModel] != nil)
        let engine = Qwen3ASREngine(modelStore: ModelStore(root: root), mayDownload: false)
        let asked = await Self.watching {
            await #expect {
                try await engine.prepare { _ in }
            } throws: { error in
                "\(error)".contains(Qwen3ASREngine.defaultModel)
                    && "\(error)".contains("nothing is fetched")
            }
        }
        #expect(asked.isEmpty)
        guard case .failed = await engine.state else {
            Issue.record("the engine should have recorded that it failed")
            return
        }
        // And nothing was made where a download would have put it.
        #expect(!FileManager.default.fileExists(atPath: root.path))
    }

    @Test("one that is there and not whole is not repaired from the network")
    func publishedAndDamaged() async throws {
        let (store, root) = try Self.store(withJunkNamed: Qwen3ASREngine.defaultModel)
        defer { try? FileManager.default.removeItem(at: root) }
        #expect(Qwen3ASREngine.isInstalled(in: store))
        let engine = Qwen3ASREngine(modelStore: store, mayDownload: false)
        let asked = await Self.watching {
            await #expect(throws: TranscriptionError.self) { try await engine.prepare { _ in } }
        }
        #expect(asked.isEmpty)
        // The files are as they were: nothing was deleted to make room for a download.
        let folder = store.folder(
            repository: Qwen3ASREngine.repository, variant: Qwen3ASREngine.defaultModel)
        let left = try FileManager.default.contentsOfDirectory(atPath: folder.path).sorted()
        #expect(left == Qwen3ASRModel.requiredFiles.sorted())
    }

    // MARK: - As the phone makes it

    /// The phone's model in a models folder, each file at the size its table gives and
    /// none of them a model's, less the ones named and with these cut short.
    private static func phoneStore(missing: Set<String> = [], short: Set<String> = []) throws
        -> (ModelStore, URL)
    {
        let root = emptyFolder()
        let store = ModelStore(root: root)
        let published = try #require(Qwen3ASREngine.published[Qwen3ASREngine.phoneModel])
        let folder = store.folder(
            repository: Qwen3ASREngine.repository, variant: Qwen3ASREngine.phoneModel)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        for file in published.files where !missing.contains(file.name) {
            let url = folder.appendingPathComponent(file.name)
            #expect(FileManager.default.createFile(atPath: url.path, contents: nil))
            // A length and no contents: a gigabyte of it takes no room.
            let handle = try FileHandle(forWritingTo: url)
            let length = short.contains(file.name) ? file.bytes / 2 : file.bytes
            try handle.truncate(atOffset: UInt64(length))
            try handle.close()
        }
        return (store, root)
    }

    private static func listing(_ store: ModelStore) throws -> [String] {
        let folder = store.folder(
            repository: Qwen3ASREngine.repository, variant: Qwen3ASREngine.phoneModel)
        return try FileManager.default.contentsOfDirectory(atPath: folder.path).sorted().map {
            let size = try FileManager.default.attributesOfItem(
                atPath: folder.appendingPathComponent($0).path)[.size]
            return "\($0) \(size ?? "?")"
        }
    }

    @Test(
        "the phone's engine, a file missing or cut short: nothing is asked for, and it is not loaded",
        arguments: [
            (["model.safetensors"], []), (["config.json"], []), ([], ["model.safetensors"]),
            ([], ["vocab.json"]), (["merges.txt"], ["model.safetensors"]),
        ] as [(Set<String>, Set<String>)])
    func phoneModelNotWhole(missing: Set<String>, short: Set<String>) async throws {
        let (store, root) = try Self.phoneStore(missing: missing, short: short)
        defer { try? FileManager.default.removeItem(at: root) }
        let before = try Self.listing(store)
        let engine = Qwen3ASREngine.forThePhone(modelStore: store)
        let asked = await Self.watching {
            await #expect {
                try await engine.prepare { _ in }
            } throws: { error in
                // That it is not all there, and not what a load said of it: the load was
                // never tried.
                "\(error)".contains(Qwen3ASREngine.phoneModel)
                    && "\(error)".contains("nothing is fetched")
            }
        }
        #expect(asked.isEmpty)
        guard case .failed = await engine.state else {
            Issue.record("the engine should have recorded that it failed")
            return
        }
        // As they were: nothing deleted, nothing put right, nothing added.
        #expect(try Self.listing(store) == before)
    }

    @Test("the phone's engine, every file at its size and none a model's: the load's own failure")
    func phoneModelNotAModel() async throws {
        let (store, root) = try Self.phoneStore()
        defer { try? FileManager.default.removeItem(at: root) }
        let before = try Self.listing(store)
        let engine = Qwen3ASREngine.forThePhone(modelStore: store)
        let asked = await Self.watching {
            await #expect {
                try await engine.prepare { _ in }
            } throws: { error in
                !"\(error)".contains("nothing is fetched")
                    && !"\(error)".contains("knows how to download")
            }
        }
        #expect(asked.isEmpty)
        #expect(try Self.listing(store) == before)
    }

    @Test("the phone's engine with no models folder at all: nothing asked for, nothing made")
    func phoneModelAbsent() async throws {
        let root = Self.emptyFolder()
        defer { try? FileManager.default.removeItem(at: root) }
        let engine = Qwen3ASREngine.forThePhone(modelStore: ModelStore(root: root))
        let asked = await Self.watching {
            await #expect(throws: (any Error).self) { try await engine.prepare { _ in } }
        }
        #expect(asked.isEmpty)
        #expect(!FileManager.default.fileExists(atPath: root.path))
    }

    @Test("a model on disk that will not load says why, and not that it is missing")
    func loadFailureIsKept() async throws {
        let (store, root) = try Self.store(withJunkNamed: "Some-Local-Model")
        defer { try? FileManager.default.removeItem(at: root) }
        for mayDownload in [false, true] {
            let engine = Qwen3ASREngine(
                model: "Some-Local-Model", modelStore: store, mayDownload: mayDownload)
            let asked = await Self.watching {
                await #expect {
                    try await engine.prepare { _ in }
                } throws: { error in
                    !"\(error)".contains("knows how to download")
                        && !"\(error)".contains("nothing is fetched")
                }
            }
            #expect(asked.isEmpty)
        }
    }
}
