import Foundation
import Testing

@testable import SayingTypePhone

@Suite("A sentence handed from the phone app to its keyboard")
struct HandoffStoreTests {

    /// A folder of this test's own, removed when it ends.
    private final class Scratch {
        let directory: URL
        init() {
            directory = FileManager.default.temporaryDirectory
                .appendingPathComponent("handoff-\(UUID().uuidString)", isDirectory: true)
        }
        deinit { try? FileManager.default.removeItem(at: directory) }
    }

    private let scratch = Scratch()
    private var store: HandoffStore { HandoffStore(directory: scratch.directory) }
    // Not a whole second, so that a date cut short would be found out.
    private let noon = Date(timeIntervalSinceReferenceDate: 800_000_000.1234567)

    @Test("what the app leaves is what the keyboard takes, to the last digit of its date")
    func roundTrip() throws {
        let left = try #require(try store.leave("今天下午三點開會。", at: noon))
        let taken = try #require(store.take(at: noon.addingTimeInterval(5)).sentence)
        #expect(taken == left)
        #expect(taken.text == "今天下午三點開會。")
        #expect(taken.date == noon)
    }

    @Test("a sentence is taken once, and is gone from the disk when it has been")
    func takenOnce() throws {
        try store.leave("第一句。", at: noon)
        #expect(store.take(at: noon).sentence != nil)
        #expect(!FileManager.default.fileExists(atPath: store.file.path))
        #expect(store.take(at: noon) == .nothing)
        #expect(store.waiting(at: noon) == nil)
    }

    @Test("looking at what waits leaves it there")
    func waitingLeavesIt() throws {
        try store.leave("還在這裡。", at: noon)
        #expect(store.waiting(at: noon)?.text == "還在這裡。")
        #expect(store.waiting(at: noon.addingTimeInterval(1))?.text == "還在這裡。")
        #expect(store.take(at: noon).sentence?.text == "還在這裡。")
    }

    @Test("a second sentence takes the place of the first: one waits, never a list")
    func replaces() throws {
        try store.leave("第一句。", at: noon)
        try store.leave("第二句。", at: noon.addingTimeInterval(3))
        let names = try FileManager.default.contentsOfDirectory(atPath: scratch.directory.path)
        #expect(names == [HandoffStore.fileName])
        #expect(store.take(at: noon.addingTimeInterval(4)).sentence?.text == "第二句。")
        #expect(store.take(at: noon.addingTimeInterval(4)) == .nothing)
    }

    @Test("a sentence that has waited too long is thrown away unread, by whoever looks")
    func expires() throws {
        try store.leave("太久了。", at: noon)
        let last = noon.addingTimeInterval(HandoffStore.longestWait)
        #expect(store.waiting(at: last) != nil)
        #expect(store.waiting(at: last.addingTimeInterval(1)) == nil)
        #expect(!FileManager.default.fileExists(atPath: store.file.path))

        try store.leave("也太久了。", at: noon)
        #expect(store.take(at: last.addingTimeInterval(60)) == .nothing)
        #expect(!FileManager.default.fileExists(atPath: store.file.path))
    }

    @Test("a sentence dated in the future is not kept for longer than was meant")
    func futureDate() throws {
        try store.leave("時鐘不對。", at: noon.addingTimeInterval(3600))
        #expect(store.waiting(at: noon) == nil)
        #expect(!FileManager.default.fileExists(atPath: store.file.path))
    }

    @Test("nothing said leaves nothing, and what was waiting stays")
    func emptyText() throws {
        try store.leave("先前那句。", at: noon)
        #expect(try store.leave("", at: noon) == nil)
        #expect(try store.leave("  \n", at: noon) == nil)
        #expect(store.waiting(at: noon)?.text == "先前那句。")
    }

    @Test("a folder that is not there, and a file that is not a sentence, read as nothing")
    func missingAndBroken() throws {
        #expect(store.waiting(at: noon) == nil)
        #expect(store.take(at: noon) == .nothing)
        store.clear()

        try FileManager.default.createDirectory(
            at: scratch.directory, withIntermediateDirectories: true)
        try Data("{\"text\": ".utf8).write(to: store.file)
        #expect(store.waiting(at: noon) == nil)
        // And it is cleared away, so it is not read again and again.
        #expect(!FileManager.default.fileExists(atPath: store.file.path))
    }

    @Test("the file and its folder are their owner's alone")
    func permissions() throws {
        try store.leave("只有自己讀得到。", at: noon)
        let manager = FileManager.default
        let file = try manager.attributesOfItem(atPath: store.file.path)
        let folder = try manager.attributesOfItem(atPath: scratch.directory.path)
        #expect((file[.posixPermissions] as? NSNumber)?.intValue == 0o600)
        #expect((folder[.posixPermissions] as? NSNumber)?.intValue == 0o700)
    }

    @Test("a sentence that cannot be removed is not handed over, however often it is asked for")
    func stuck() throws {
        try store.leave("刪不掉就不貼。", at: noon)
        let manager = FileManager.default
        // A folder that may be read and not written to, as a keyboard's might be: the
        // file in it can be opened and cannot be removed.
        try manager.setAttributes([.posixPermissions: 0o500], ofItemAtPath: scratch.directory.path)
        defer {
            try? manager.setAttributes(
                [.posixPermissions: 0o700], ofItemAtPath: scratch.directory.path)
        }
        #expect(store.waiting(at: noon)?.text == "刪不掉就不貼。")
        #expect(store.take(at: noon) == .stuck)
        #expect(store.take(at: noon) == .stuck)
        #expect(manager.fileExists(atPath: store.file.path))

        // Once it can be removed it is handed over, and once.
        try manager.setAttributes([.posixPermissions: 0o700], ofItemAtPath: scratch.directory.path)
        #expect(store.take(at: noon).sentence?.text == "刪不掉就不貼。")
        #expect(store.take(at: noon) == .nothing)
    }

    @Test("a file that cannot be opened is left where it is, until it has waited too long")
    func cannotBeOpened() throws {
        try store.leave("鎖著的時候讀不到。", at: noon)
        let manager = FileManager.default
        // Its own date is what says how long it has waited, since what is in it cannot.
        try manager.setAttributes(
            [.modificationDate: noon, .posixPermissions: 0o000], ofItemAtPath: store.file.path)

        #expect(store.waiting(at: noon.addingTimeInterval(5)) == nil)
        #expect(store.take(at: noon.addingTimeInterval(5)) == .nothing)
        // Not rubbish: it may be readable in a moment.
        #expect(manager.fileExists(atPath: store.file.path))

        try manager.setAttributes([.posixPermissions: 0o600], ofItemAtPath: store.file.path)
        #expect(store.waiting(at: noon.addingTimeInterval(6))?.text == "鎖著的時候讀不到。")

        try manager.setAttributes(
            [.modificationDate: noon, .posixPermissions: 0o000], ofItemAtPath: store.file.path)
        let late = noon.addingTimeInterval(HandoffStore.longestWait + 1)
        #expect(store.waiting(at: late) == nil)
        #expect(!manager.fileExists(atPath: store.file.path))
    }

    @Test("a sentence carries the press it answers across the folder, or none when none asked")
    func carriesThePress() throws {
        let press = UUID()
        let left = try #require(try store.leave("回答這一次按鍵。", answering: press, at: noon))
        #expect(left.answers == press)
        #expect(store.waiting(at: noon)?.answers == press)
        #expect(store.take(at: noon).sentence?.answers == press)

        try store.leave("沒有人問的。", at: noon)
        #expect(store.waiting(at: noon)?.answers == nil)
    }

    @Test("a sentence both programs lost track of lies in the folder for half a minute at most")
    func backstop() throws {
        #expect(HandoffStore.longestWait == 30)
        try store.leave("沒有人回來拿。", answering: UUID(), at: noon)
        #expect(store.waiting(at: noon.addingTimeInterval(31)) == nil)
        #expect(!FileManager.default.fileExists(atPath: store.file.path))
    }

    @Test("a program built without the group has no shared folder, and says so with nil")
    func noGroup() {
        // The test runner's own bundle names no group.
        #expect(SharedContainer.group(in: .main) == nil)
        #expect(SharedContainer.directory(in: .main) == nil)
    }
}
