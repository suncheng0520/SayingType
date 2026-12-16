import Foundation
import Testing

@testable import SayingTypeCore

@Suite("Model store")
struct ModelStoreTests {

    private let repository = "example/speech-models"
    private let parts = ["Encoder.bin", "Decoder.bin"]

    private func temporaryRoot() throws -> URL {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("sayingtype-models-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    /// Lays a model down the way a finished download leaves it.
    private func install(_ variant: String, parts: [String], in store: ModelStore) throws {
        let folder = store.folder(repository: repository, variant: variant)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        for part in parts {
            try Data("x".utf8).write(to: folder.appendingPathComponent(part))
        }
    }

    @Test("models live in SayingType's own folder, not in Documents")
    func defaultRootIsOurs() {
        let path = ModelStore().root.path
        #expect(path.hasSuffix("/SayingType/models"))
        #expect(!path.contains("/Documents/"))
    }

    @Test("the layout is the hub's, so a download lands where the store looks")
    func layoutMatchesTheHub() throws {
        let root = try temporaryRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let folder = ModelStore(root: root).folder(repository: repository, variant: "small")
        #expect(folder.path == root.path + "/models/example/speech-models/small")
    }

    @Test("a model with every part is found")
    func completeModelIsFound() throws {
        let root = try temporaryRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let store = ModelStore(root: root)
        try install("small", parts: parts, in: store)
        let found = store.installedFolder(
            repository: repository, variant: "small", requiredItems: parts)
        #expect(found == store.folder(repository: repository, variant: "small"))
    }

    @Test("nothing on disk means not installed")
    func missingModelIsNotFound() throws {
        let root = try temporaryRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let store = ModelStore(root: root)
        #expect(
            store.installedFolder(repository: repository, variant: "small", requiredItems: parts)
                == nil)
    }

    @Test("an interrupted download, with a part missing, is not installed")
    func partialModelIsNotFound() throws {
        let root = try temporaryRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let store = ModelStore(root: root)
        try install("small", parts: ["Encoder.bin"], in: store)
        #expect(
            store.installedFolder(repository: repository, variant: "small", requiredItems: parts)
                == nil)
    }

    @Test("a model is matched by its whole name, never by a longer one that contains it")
    func variantIsMatchedExactly() throws {
        let root = try temporaryRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let store = ModelStore(root: root)
        try install("large-quantised", parts: parts, in: store)
        #expect(
            store.installedFolder(repository: repository, variant: "large", requiredItems: parts)
                == nil)
    }

    @Test("a name that would step outside the store finds nothing")
    func pathLikeNamesAreRefused() throws {
        let root = try temporaryRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let store = ModelStore(root: root)
        try install("small", parts: parts, in: store)
        for name in ["", "..", "../speech-models/small", "small/../small", ".hidden"] {
            #expect(
                store.installedFolder(repository: repository, variant: name, requiredItems: parts)
                    == nil)
        }
    }

    @Test("a file where the model folder should be is not a model")
    func fileIsNotAFolder() throws {
        let root = try temporaryRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let store = ModelStore(root: root)
        let folder = store.folder(repository: repository, variant: "small")
        try FileManager.default.createDirectory(
            at: folder.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data("x".utf8).write(to: folder)
        #expect(
            store.installedFolder(repository: repository, variant: "small", requiredItems: [])
                == nil)
    }
}
