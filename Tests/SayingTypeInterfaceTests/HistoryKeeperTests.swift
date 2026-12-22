import Foundation
import SayingTypeCore
import Testing

@testable import SayingTypeInterface

@Suite("Keeping sentences only when asked")
@MainActor
struct HistoryKeeperTests {

    private func scratch() -> (AppSettings, URL) {
        let name = "dev.sayingtype.tests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: name)!
        defaults.removePersistentDomain(forName: name)
        let settings = AppSettings(
            defaults: defaults, models: [AppSettings.Model(name: "a", title: "A")],
            defaultModel: "a")
        let folder = FileManager.default.temporaryDirectory
            .appendingPathComponent("sayingtype-keeper-\(UUID().uuidString)", isDirectory: true)
        return (settings, folder)
    }

    private func sentence(_ text: String) -> KeptSentence {
        KeptSentence(
            date: Date(), text: text, recognised: text, reachedCursor: true, engine: "a",
            mode: "correct", profile: "writing", result: nil)
    }

    @Test("with keeping off nothing is written, and with it on each sentence is")
    func onlyWhenOn() throws {
        let (settings, folder) = scratch()
        defer { try? FileManager.default.removeItem(at: folder) }
        let keeper = HistoryKeeper(settings: settings, status: DictationStatus(), directory: folder)

        keeper.keep(sentence("關著的時候說的"))
        keeper.store.waitUntilDone()
        #expect(!FileManager.default.fileExists(atPath: folder.path))

        settings.keepsHistory = true
        keeper.keep(sentence("打開以後說的"))
        keeper.store.waitUntilDone()
        #expect(HistoryStore.read(keeper.store.file).sentences.map(\.text) == ["打開以後說的"])

        // Off again: nothing more is kept, and what was kept stays.
        settings.keepsHistory = false
        keeper.keep(sentence("又關掉以後說的"))
        keeper.store.waitUntilDone()
        #expect(HistoryStore.read(keeper.store.file).sentences.map(\.text) == ["打開以後說的"])
    }

    @Test("deleting takes everything kept, whatever the setting")
    func deleting() async throws {
        let (settings, folder) = scratch()
        defer { try? FileManager.default.removeItem(at: folder) }
        let status = DictationStatus()
        let keeper = HistoryKeeper(settings: settings, status: status, directory: folder)
        settings.keepsHistory = true
        keeper.keep(sentence("要刪掉的"))
        keeper.store.waitUntilDone()
        settings.keepsHistory = false
        await withCheckedContinuation { done in
            keeper.deleteAll { done.resume() }
        }
        #expect(!FileManager.default.fileExists(atPath: keeper.store.file.path))
        #expect(status.keptHistory == .none)
    }

    @Test("what was kept is put back only while keeping is on, and counted either way")
    func restoring() async throws {
        let (settings, folder) = scratch()
        defer { try? FileManager.default.removeItem(at: folder) }
        let status = DictationStatus()
        let keeper = HistoryKeeper(settings: settings, status: status, directory: folder)
        settings.keepsHistory = true
        for text in ["第一句", "第二句", "第三句"] { keeper.keep(sentence(text)) }
        keeper.store.waitUntilDone()

        let restored: [String] = await withCheckedContinuation { done in
            keeper.restore(newest: 2) { kept in done.resume(returning: kept.map(\.text)) }
        }
        #expect(restored == ["第三句", "第二句"])
        #expect(status.keptHistory.sentences == 3)

        settings.keepsHistory = false
        var given = false
        keeper.restore(newest: 2) { _ in given = true }
        keeper.store.waitUntilDone()
        try await Task.sleep(for: .milliseconds(100))
        #expect(!given)
        #expect(status.keptHistory.sentences == 3)
    }
}
