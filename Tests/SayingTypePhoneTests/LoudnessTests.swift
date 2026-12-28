import Foundation
import Testing

@testable import SayingTypePhone

@Suite("How loud the voice is, said by the app in eight bytes the keyboard reads")
struct LoudnessTests {

    /// A folder of this test's own, removed when it ends.
    private final class Scratch {
        let directory: URL
        init() {
            directory = FileManager.default.temporaryDirectory
                .appendingPathComponent("loudness-\(UUID().uuidString)", isDirectory: true)
        }
        deinit { try? FileManager.default.removeItem(at: directory) }
    }

    private let scratch = Scratch()
    private var folder: URL { scratch.directory }
    private var file: URL { folder.appendingPathComponent(LoudnessLine.fileName) }

    private func isThere(_ url: URL) -> Bool { FileManager.default.fileExists(atPath: url.path) }

    // MARK: - The word

    @Test("a loudness and its moment cross as one word and come back the same")
    func crossesWhole() throws {
        let said = Loudness(0.3, at: 123_456.789)
        let heard = try #require(Loudness(word: said.word))
        #expect(heard == said)
        #expect(abs(heard.level - 0.3) < 1.0 / 65_535)
        #expect(abs(heard.stamp - 123_456.789) < 0.000_5)
        // And what was heard says the same word again: nothing drifts on the way.
        #expect(heard.word == said.word)
    }

    @Test("the moment is kept to the thousandth of a second, and the loudness in 65,535 steps")
    func steps() {
        #expect(Loudness(0.5, at: 10.000_4).stamp == 10)
        #expect(Loudness(0.5, at: 10.000_6).stamp == 10.001)
        #expect(Loudness(1, at: 1).level == 1)
        #expect(Loudness(0, at: 1).level == 0)
        #expect(Loudness(0.000_02, at: 1).level > 0)
        // Twelve days of running, and the loudness is still in the word's low end.
        let late = Loudness(0.25, at: 1_000_000.5)
        #expect(late.word & 0xFFFF == UInt64((0.25 * 65_535 as Float).rounded()))
        #expect(late.word >> 16 == 1_000_000_500)
    }

    @Test("what is no loudness is brought to the nearer end, and no moment to none")
    func outOfRange() {
        #expect(Loudness(-0.5, at: 1).level == 0)
        #expect(Loudness(7, at: 1).level == 1)
        #expect(Loudness(.infinity, at: 1).level == 1)
        #expect(Loudness(-.infinity, at: 1).level == 0)
        #expect(Loudness(.nan, at: 1).level == 0)
        #expect(Loudness(0.5, at: -3).stamp == 0)
        #expect(Loudness(0.5, at: .nan).stamp == 0)
        #expect(Loudness(0.5, at: .infinity).stamp == 0)
    }

    @Test("a word of nothing but zeros is nothing said, and silence at a moment is not that word")
    func nothing() {
        #expect(Loudness(word: 0) == nil)
        let silence = Loudness(0, at: 42)
        #expect(silence.word != 0)
        #expect(Loudness(word: silence.word) == silence)
    }

    // MARK: - The eight bytes

    @Test("the app makes eight bytes that say nothing, its owner's alone")
    func made() throws {
        let speaker = try #require(LoudnessLine.speaker(in: folder))
        let attributes = try FileManager.default.attributesOfItem(atPath: file.path)
        #expect(attributes[.size] as? Int == 8)
        #expect(attributes[.posixPermissions] as? Int == 0o600)
        #expect(try Data(contentsOf: file) == Data(count: 8))
        #expect(!isThere(folder.appendingPathComponent(LoudnessLine.newFileName)))
        #expect(speaker.heard() == nil)
        let listener = try #require(LoudnessLine.listener(in: folder))
        #expect(listener.heard() == nil)
    }

    @Test("what the app says, the keyboard reads at once, and each word takes the last one's place")
    func saidAndHeard() throws {
        let speaker = try #require(LoudnessLine.speaker(in: folder))
        let listener = try #require(LoudnessLine.listener(in: folder))
        let first = Loudness(0.2, at: 100)
        speaker.say(first)
        #expect(listener.heard() == first)
        let second = Loudness(0.05, at: 100.05)
        speaker.say(second)
        #expect(listener.heard() == second)
        // Read twice, it is still there: reading takes nothing away.
        #expect(listener.heard() == second)
        // And it is the file that carries it: these are the eight bytes on the disk.
        let bytes = try Data(contentsOf: file)
        #expect(bytes.withUnsafeBytes { $0.loadUnaligned(as: UInt64.self) } == second.word)
    }

    @Test("a keyboard that began to read after the app had spoken hears the last word")
    func mappedLater() throws {
        let speaker = try #require(LoudnessLine.speaker(in: folder))
        let said = Loudness(0.4, at: 7)
        speaker.say(said)
        #expect(try #require(LoudnessLine.listener(in: folder)).heard() == said)
    }

    @Test("the keyboard's end cannot say anything")
    func listenerIsMute() throws {
        let speaker = try #require(LoudnessLine.speaker(in: folder))
        let listener = try #require(LoudnessLine.listener(in: folder))
        let said = Loudness(0.4, at: 7)
        speaker.say(said)
        listener.say(Loudness(0.9, at: 8))
        listener.end()
        #expect(speaker.heard() == said)
        #expect(isThere(file))
    }

    @Test("the recording over: the app says nothing, the file is gone, and nothing more is said")
    func ended() throws {
        let speaker = try #require(LoudnessLine.speaker(in: folder))
        let listener = try #require(LoudnessLine.listener(in: folder))
        speaker.say(Loudness(0.6, at: 3))
        speaker.end()
        // The keyboard that still has it mapped hears nothing, not the last loud word.
        #expect(listener.heard() == nil)
        #expect(!isThere(file))
        speaker.say(Loudness(0.9, at: 4))
        #expect(listener.heard() == nil)
        // Twice is once.
        speaker.end()
        #expect(LoudnessLine.listener(in: folder) == nil)
    }

    @Test("an app's end that is let go without being ended says nothing as it goes")
    func letGo() throws {
        var speaker = LoudnessLine.speaker(in: folder)
        let listener = try #require(LoudnessLine.listener(in: folder))
        speaker?.say(Loudness(0.6, at: 3))
        #expect(listener.heard() != nil)
        speaker = nil
        #expect(listener.heard() == nil)
    }

    @Test("a new recording has a new file: a keyboard still reading the last one hears nothing")
    func madeAnew() throws {
        let first = try #require(LoudnessLine.speaker(in: folder))
        let old = try #require(LoudnessLine.listener(in: folder))
        first.say(Loudness(0.6, at: 3))
        first.end()

        let second = try #require(LoudnessLine.speaker(in: folder))
        let said = Loudness(0.3, at: 9)
        second.say(said)
        #expect(old.heard() == nil)
        #expect(try #require(LoudnessLine.listener(in: folder)).heard() == said)
    }

    @Test("an app stopped in the middle left its last word, and the next one's file is still new")
    func afterAStop() throws {
        // Never ended and never let go: what a stopped app leaves.
        let stopped = try #require(LoudnessLine.speaker(in: folder))
        let old = try #require(LoudnessLine.listener(in: folder))
        let last = Loudness(0.8, at: 50)
        stopped.say(last)

        let next = try #require(LoudnessLine.speaker(in: folder))
        // The old file is not cut short under the keyboard that has it mapped: it still
        // reads the stopped app's last word, which its age will give away.
        #expect(old.heard() == last)
        #expect(try #require(LoudnessLine.listener(in: folder)).heard() == nil)
        next.say(Loudness(0.1, at: 60))
        #expect(old.heard() == last)
        withExtendedLifetime(stopped) {}
    }

    @Test("with no file, or one that is not a whole word long, the keyboard maps nothing")
    func nothingToMap() throws {
        #expect(LoudnessLine.listener(in: folder) == nil)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try Data([1, 2, 3]).write(to: file)
        #expect(LoudnessLine.listener(in: folder) == nil)
        try Data().write(to: file)
        #expect(LoudnessLine.listener(in: folder) == nil)
        // A folder of that name is not a file of eight bytes either.
        try FileManager.default.removeItem(at: file)
        try FileManager.default.createDirectory(at: file, withIntermediateDirectories: true)
        #expect(LoudnessLine.listener(in: folder) == nil)
    }

    @Test("where the folder cannot be made, the app has nothing to say it in and goes on")
    func cannotBeMade() throws {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let notAFolder = folder.appendingPathComponent("a-file")
        try Data([1]).write(to: notAFolder)
        #expect(LoudnessLine.speaker(in: notAFolder) == nil)
    }

    @Test("the app, starting, removes what a run before it left")
    func cleared() throws {
        let stopped = try #require(LoudnessLine.speaker(in: folder))
        stopped.say(Loudness(0.8, at: 50))
        let half = folder.appendingPathComponent(LoudnessLine.newFileName)
        try Data(count: 8).write(to: half)
        LoudnessLine.clear(in: folder)
        #expect(!isThere(file))
        #expect(!isThere(half))
        // With nothing there it is no error.
        LoudnessLine.clear(in: folder)
        withExtendedLifetime(stopped) {}
    }
}
