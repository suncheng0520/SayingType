import Foundation

/// The recognisers a person may choose between on the phone.
public enum Recogniser: String, CaseIterable, Equatable, Sendable {
    /// The system's own. No download, and what the app used before there was a choice.
    case builtIn = "built-in"
    /// Qwen3-ASR's smaller model on MLX, when its files are on the phone.
    case model = "qwen3-asr-0.6b"
}

/// What a person chose on the phone and the app keeps: which recogniser, and whether a
/// sentence ends with the full stop its recogniser wrote.
///
/// **Somebody who never chose has nothing saved.** No key means the built-in recogniser
/// and the full stop left where it is, and choosing those again takes the key away, so
/// the phone is as it was before anybody looked. Nothing here is a word that was said.
///
/// It is given its `UserDefaults`, so that it is tested on a store of the test's own.
public struct PhoneSettings {

    static let recogniserKey = "recogniser"
    /// Kept the way the Mac keeps it: what is saved is that the full stop is left off.
    static let fullStopKey = "dropsFinalFullStop"
    /// The shipped rule that leaves the full stop off the end; `rules/default.yaml`.
    public static let fullStopRule = "punctuation.final-full-stop"

    private let defaults: UserDefaults

    public init(defaults: UserDefaults) {
        self.defaults = defaults
    }

    /// The recogniser that was chosen. What is saved and is no recogniser this version
    /// knows is the built-in one.
    ///
    /// **Chosen is not the same as used**: the model writes a sentence only when its
    /// files are on the phone and `ModelUse` says so.
    public var recogniser: Recogniser {
        get {
            defaults.string(forKey: Self.recogniserKey).flatMap(Recogniser.init) ?? .builtIn
        }
        nonmutating set {
            if newValue == .builtIn {
                defaults.removeObject(forKey: Self.recogniserKey)
            } else {
                defaults.set(newValue.rawValue, forKey: Self.recogniserKey)
            }
        }
    }

    /// Whether a sentence keeps the full stop its recogniser ended it with. On until a
    /// person switches it off. The built-in recogniser writes none, and none is added.
    public var endsWithFullStop: Bool {
        get { !defaults.bool(forKey: Self.fullStopKey) }
        nonmutating set {
            if newValue {
                defaults.removeObject(forKey: Self.fullStopKey)
            } else {
                defaults.set(true, forKey: Self.fullStopKey)
            }
        }
    }

    /// The shipped rules these settings ask for, for `Pipeline.load(enabledRules:)`.
    public var enabledRules: [String] {
        endsWithFullStop ? [] : [Self.fullStopRule]
    }
}
