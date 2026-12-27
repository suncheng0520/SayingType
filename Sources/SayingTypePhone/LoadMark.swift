import Foundation

/// A file that is there while the model is being loaded, and at no other time: what a
/// launch looks for to know that the last run ended inside a load.
///
/// A file and not a setting, because it has to be on the disk before the load begins,
/// and a load can be the app's last moment: a file that was made is there when the call
/// returns, whatever happens to the app next.
///
/// It is made beside the model's files, in a folder that is there whenever a load can
/// begin. It makes no folder: for somebody who never had a model there is nowhere to
/// put it and nothing that asks.
public struct LoadMark: Sendable {

    public let file: URL

    public init(file: URL) {
        self.file = file
    }

    public var isThere: Bool {
        FileManager.default.fileExists(atPath: file.path)
    }

    /// - Returns: whether the mark is there now. False where its folder is not.
    @discardableResult
    public func set() -> Bool {
        isThere || FileManager.default.createFile(atPath: file.path, contents: nil)
    }

    public func clear() {
        try? FileManager.default.removeItem(at: file)
    }
}
