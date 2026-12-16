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
}
