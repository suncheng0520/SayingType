import Foundation

/// The models already on disk, so that one which is there can be used without asking the
/// network whether it is.
///
/// A dictation tool whose promise is that nothing leaves the machine should not open a
/// connection every time it starts. The download library does: given a model name it asks
/// the hub for the file list before looking at what it already has, so the app contacted
/// the network on every launch and could not start at all without one. Looking here first
/// means the network is used once per model, for the download, and never again.
///
/// The layout is the hub's own, `models/<repository>/<variant>` under the root, so what the
/// download library writes is what this finds. Nothing here knows about any one engine.
public struct ModelStore: Sendable {

    public let root: URL

    public init(root: URL = UserLocations.modelsDirectory) {
        self.root = root
    }

    /// Where a model would be, whether or not it is there.
    public func folder(repository: String, variant: String) -> URL {
        root
            .appendingPathComponent("models", isDirectory: true)
            .appendingPathComponent(repository, isDirectory: true)
            .appendingPathComponent(variant, isDirectory: true)
    }

    /// The folder of a model that is present with every part it needs, or nil.
    ///
    /// A download that was interrupted leaves the folder behind with parts missing, so the
    /// folder existing proves nothing. `requiredItems` are the parts the engine cannot load
    /// without. This is a first check, not a guarantee: a part can exist and still be
    /// incomplete inside, which is why a caller that fails to load what this returned should
    /// fall back to the download, which repairs it.
    public func installedFolder(
        repository: String,
        variant: String,
        requiredItems: [String]
    ) -> URL? {
        guard !variant.isEmpty, !variant.contains("/"), !variant.hasPrefix(".") else { return nil }
        let candidate = folder(repository: repository, variant: variant)
        var isDirectory: ObjCBool = false
        guard FileManager.default.fileExists(atPath: candidate.path, isDirectory: &isDirectory),
            isDirectory.boolValue
        else { return nil }
        for item in requiredItems {
            let path = candidate.appendingPathComponent(item).path
            guard FileManager.default.fileExists(atPath: path) else { return nil }
        }
        return candidate
    }

    /// Asks the system to leave the models folder out of backups, and reads back whether
    /// the folder now says so.
    ///
    /// A model is a gigabyte that can be put back from where it came, and a backup is no
    /// place for it. The mark goes on the folder everything is under: a folder's mark
    /// covers what is in it, and nothing that puts a model's files there replaces that
    /// folder, where the system may drop the mark from a file that is written anew.
    ///
    /// **It is a request.** Nothing here can see a backup, so what this says is that the
    /// folder is marked, and never that anything was kept out of one.
    ///
    /// - Returns: whether the folder carries the mark, read from the disk after it was
    ///   set; nil when there is no models folder, and then none is made.
    public func markNotForBackup() -> Bool? {
        var isDirectory: ObjCBool = false
        guard FileManager.default.fileExists(atPath: root.path, isDirectory: &isDirectory),
            isDirectory.boolValue
        else { return nil }
        var folder = root
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try? folder.setResourceValues(values)
        return isMarkedNotForBackup
    }

    /// Whether the models folder carries the mark now, by the disk: asked of a URL made
    /// for the question, which remembers nothing it was told.
    public var isMarkedNotForBackup: Bool {
        let asked = URL(fileURLWithPath: root.path, isDirectory: true)
        let values = try? asked.resourceValues(forKeys: [.isExcludedFromBackupKey])
        return values?.isExcludedFromBackup ?? false
    }
}
