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

    @Test("the models folder is marked as not for backup, and says so when asked afresh")
    func markedNotForBackup() throws {
        let root = try temporaryRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let store = ModelStore(root: root)
        #expect(!store.isMarkedNotForBackup)
        #expect(store.markNotForBackup() == true)
        // Another store on the same folder, which was told nothing: the disk says it.
        #expect(ModelStore(root: root).isMarkedNotForBackup)
        // Said again, it is still marked; and a model put in afterwards changes nothing.
        try install("small", parts: parts, in: store)
        #expect(ModelStore(root: root).isMarkedNotForBackup)
        #expect(store.markNotForBackup() == true)
    }

    @Test("with no models folder there is nothing to mark, and none is made to be marked")
    func nothingToMark() throws {
        let root = try temporaryRoot().appendingPathComponent("models", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root.deletingLastPathComponent()) }
        let store = ModelStore(root: root)
        #expect(store.markNotForBackup() == nil)
        #expect(!store.isMarkedNotForBackup)
        #expect(!FileManager.default.fileExists(atPath: root.path))
        // A file of that name is no folder either.
        try Data("x".utf8).write(to: root)
        #expect(store.markNotForBackup() == nil)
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
