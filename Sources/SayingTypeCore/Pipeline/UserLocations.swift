import Foundation

/// Where one person's own data lives: outside the repository and outside the app bundle.
///
/// The `dictionary/` directory in the repository is what ships to everyone. A person's own
/// vocabulary is a different thing. It names the people they know and records what they have
/// been talking about, so it cannot live anywhere that is published, and it has to survive
/// the app being rebuilt, which replaces the bundle wholesale.
///
/// Nothing in `SayingTypeCore` reads these on its own. The app and the command line pass them
/// in, so the tests, which pass nothing, never touch one person's files.
public enum UserLocations {

    /// `~/Library/Application Support/SayingType`.
    public static var root: URL {
        let support =
            FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSHomeDirectory())
            .appendingPathComponent("Library/Application Support", isDirectory: true)
        return support.appendingPathComponent("SayingType", isDirectory: true)
    }

    /// Personal dictionaries, in the same format as `dictionary/`. Loaded after the shipped
    /// ones, so on a conflict the person's own entry wins.
    public static var dictionaryDirectory: URL {
        root.appendingPathComponent("dictionary", isDirectory: true)
    }

    /// Personal rules, in the same format as `rules/`. Every file here applies whatever the
    /// profile, after the shipped rules, in name order. They are the corrections a
    /// dictionary entry cannot state: a word that is wrong only in some company.
    public static var rulesDirectory: URL {
        root.appendingPathComponent("rules", isDirectory: true)
    }

    /// Recordings of the person's own voice with the text they were reading, for comparing
    /// recognition engines.
    public static var benchmarkDirectory: URL {
        root.appendingPathComponent("bench", isDirectory: true)
    }

    /// Recognition models, downloaded the first time each is used.
    ///
    /// Not personal, but several gigabytes, and the library that downloads them would
    /// otherwise put them in `~/Documents/huggingface`. That is the wrong place twice over.
    /// Reading the Documents folder is something macOS asks permission for, per program, so
    /// a model one program downloaded there can be unreadable to the next: on this machine a
    /// model fetched earlier could no longer be opened, with an error about a metadata file
    /// that could be neither read nor removed. And a person's Documents folder is theirs,
    /// not somewhere a tool should leave two gigabytes without saying so.
    public static var modelsDirectory: URL {
        root.appendingPathComponent("models", isDirectory: true)
    }
}

/// One of a person's own files that could not be used, and why.
///
/// A shipped file that cannot be read is a fault in this project and stops everything. A
/// person's own file is something they edit by hand, and a slip in it must not cost them
/// the sentence they have just said: the file is left out, the rest goes on, and this says
/// which file and why, for whoever built the pipeline to show.
public struct PersonalFileProblem: Sendable, Equatable, CustomStringConvertible {
    /// The file's name, without its folder.
    public var file: String
    public var detail: String

    public init(file: String, detail: String) {
        self.file = file
        self.detail = detail
    }

    public var description: String { "\(file): \(detail)" }
}
