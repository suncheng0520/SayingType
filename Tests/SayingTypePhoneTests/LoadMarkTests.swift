import Foundation
import Testing

@testable import SayingTypePhone

/// A load that was the app's end is not begun again by itself.
///
/// The mark is a file in a folder of the test's own, and the settings a store of the
/// test's own. "The next launch" is a settings and a runner made afresh over the same
/// two, which is all a launch has of the run before.
@Suite("The mark of a load under way, and the launch that finds it")
@MainActor
struct LoadMarkTests {

    private final class Store {
        let name = "sayingtype-test-\(UUID().uuidString)"
        let defaults: UserDefaults
        init() { defaults = UserDefaults(suiteName: name)! }
        deinit { defaults.removePersistentDomain(forName: name) }
        var saved: [String: Any] { defaults.persistentDomain(forName: name) ?? [:] }
    }

    /// A model whose load never ends, as one that ends the app never does.
    private actor EndlessModel: ChosenModel {
        private(set) var loads = 0
        func load() async throws {
            loads += 1
            await withUnsafeContinuation { (_: UnsafeContinuation<Void, Never>) in }
        }
        func letGo() async {}
        func write(_ samples: [Float]) async throws -> String? { nil }
    }

    private final class Count {
        var made = 0
    }

    private let store = Store()
    private let folder: URL
    private var settings: PhoneSettings { PhoneSettings(defaults: store.defaults) }
    private var mark: LoadMark { LoadMark(file: folder.appendingPathComponent("loading")) }

    init() throws {
        folder = FileManager.default.temporaryDirectory
            .appendingPathComponent("sayingtype-loadmark-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    private func tidy() { try? FileManager.default.removeItem(at: folder) }

    /// A runner as a launch makes it: what was chosen is read from the settings, and the
    /// mark is the one on the disk.
    private func launch(counting count: Count, model: any ChosenModel) -> ModelRunner {
        let mark = mark
        let runner = ModelRunner(
            make: {
                count.made += 1
                return model
            },
            markLoad: { isLoading in
                if isLoading { mark.set() } else { mark.clear() }
            })
        runner.settings(isChosen: settings.recogniser == .model, isOnThePhone: true)
        return runner
    }

    // MARK: - The mark

    @Test("the mark is a file: there once set, gone once cleared, and either twice is the same")
    func setAndClear() {
        defer { tidy() }
        #expect(!mark.isThere)
        #expect(mark.set())
        #expect(mark.isThere)
        #expect(mark.set())
        // Another made on the same file sees it: it is on the disk.
        #expect(LoadMark(file: mark.file).isThere)
        mark.clear()
        #expect(!mark.isThere)
        mark.clear()
        #expect(!mark.isThere)
    }

    @Test("where its folder is not, it is not set, and no folder is made for it")
    func noFolder() {
        defer { tidy() }
        let nowhere = LoadMark(file: folder.appendingPathComponent("models/loading"))
        #expect(!nowhere.set())
        #expect(!nowhere.isThere)
        let above = folder.appendingPathComponent("models")
        #expect(!FileManager.default.fileExists(atPath: above.path))
        nowhere.clear()
    }

    // MARK: - The launch

    @Test("no mark: a launch takes nothing back, whatever was chosen")
    func noMark() {
        defer { tidy() }
        #expect(!settings.takeBack(after: mark))
        #expect(store.saved.isEmpty)
        settings.recogniser = .model
        #expect(!settings.takeBack(after: mark))
        #expect(settings.recogniser == .model)
        #expect(!settings.wasTakenBack)
        #expect(store.saved.keys.sorted() == ["recogniser"])
    }

    @Test("the mark there and the model chosen: back to the built-in one, saved, and the mark gone")
    func takenBack() {
        defer { tidy() }
        settings.recogniser = .model
        mark.set()
        #expect(settings.takeBack(after: mark))
        // A settings made afresh says the same: it is saved.
        #expect(PhoneSettings(defaults: store.defaults).recogniser == .builtIn)
        #expect(PhoneSettings(defaults: store.defaults).wasTakenBack)
        #expect(store.saved.keys.sorted() == ["modelTakenBack"])
        #expect(!mark.isThere)
        // Once: the launch after that finds no mark and has nothing to say.
        #expect(!settings.takeBack(after: mark))
        #expect(settings.wasTakenBack)
    }

    @Test("the mark there and the built-in one chosen already: the mark goes, and nothing is said")
    func nothingToTakeBack() {
        defer { tidy() }
        mark.set()
        #expect(!settings.takeBack(after: mark))
        #expect(!mark.isThere)
        #expect(!settings.wasTakenBack)
        #expect(store.saved.isEmpty)
    }

    @Test("choosing again, either one, ends what the app did by itself")
    func chosenAgain() {
        defer { tidy() }
        settings.recogniser = .model
        mark.set()
        #expect(settings.takeBack(after: mark))
        settings.recogniser = .model
        #expect(!settings.wasTakenBack)
        #expect(store.saved.keys.sorted() == ["recogniser"])

        mark.set()
        #expect(settings.takeBack(after: mark))
        settings.recogniser = .builtIn
        #expect(!settings.wasTakenBack)
        #expect(store.saved.isEmpty)
    }

    @Test("with the model chosen, however that came to be, nothing is said to be taken back")
    func neverWithTheModelChosen() {
        defer { tidy() }
        settings.recogniser = .model
        mark.set()
        #expect(settings.takeBack(after: mark))
        // Not by a person choosing here: the key written by something else.
        store.defaults.set("qwen3-asr-0.6b", forKey: "recogniser")
        #expect(settings.recogniser == .model)
        #expect(!settings.wasTakenBack)
    }

    @Test("a launch with the mark there makes no engine, however the app is then used")
    func aLaunchWithTheMark() async {
        defer { tidy() }
        settings.recogniser = .model
        mark.set()

        // The launch: the mark is looked for before anything is said to the runner.
        #expect(settings.takeBack(after: mark))
        let count = Count()
        let model = EndlessModel()
        let runner = launch(counting: count, model: model)
        for _ in 0..<3 {
            runner.cameToFront()
            runner.windowWentUp()
            runner.recordingBegan()
            #expect(await runner.write([0, 0, 0], seconds: 3) == .builtIn(.notChosen))
            runner.windowWentDown()
            runner.leftTheFront()
        }
        try? await Task.sleep(for: .milliseconds(60))
        #expect(count.made == 0)
        #expect(await model.loads == 0)
        #expect(!mark.isThere)
    }

    @Test("a load that never ends, then the app gone: the launch after it loads nothing")
    func theRunBeforeEndedInALoad() async {
        defer { tidy() }
        settings.recogniser = .model

        // The run that ends in its load. It is in front, so the mark stays.
        let first = Count()
        let stuck = EndlessModel()
        var runner: ModelRunner? = launch(counting: first, model: stuck)
        #expect(!settings.takeBack(after: mark))
        runner?.cameToFront()
        #expect(first.made == 1)
        #expect(mark.isThere)
        while await stuck.loads == 0 { try? await Task.sleep(for: .milliseconds(5)) }
        // The app is gone: nothing of it is left but the disk.
        runner = nil

        // The launch after.
        #expect(settings.takeBack(after: mark))
        let second = Count()
        let other = EndlessModel()
        let next = launch(counting: second, model: other)
        next.cameToFront()
        next.recordingBegan()
        try? await Task.sleep(for: .milliseconds(60))
        #expect(second.made == 0)
        #expect(await other.loads == 0)
        #expect(settings.recogniser == .builtIn)

        // The person chooses it again: that is them saying to try, and it is tried.
        settings.recogniser = .model
        next.settings(isChosen: true, isOnThePhone: true)
        #expect(second.made == 1)
        #expect(mark.isThere)
    }

    @Test("a run that ended behind another app, mid-load: nothing is taken back")
    func endedBehind() async {
        defer { tidy() }
        settings.recogniser = .model
        let count = Count()
        var runner: ModelRunner? = launch(counting: count, model: EndlessModel())
        runner?.cameToFront()
        #expect(mark.isThere)
        runner?.leftTheFront()
        #expect(!mark.isThere)
        runner = nil

        #expect(!settings.takeBack(after: mark))
        #expect(settings.recogniser == .model)
    }
}
