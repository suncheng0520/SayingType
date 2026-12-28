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
/// One thing the app decides by itself: `takeBack(after:)`, at a launch that follows a
/// load of the model in which the app ended.
///
/// It is given its `UserDefaults`, so that it is tested on a store of the test's own.
public struct PhoneSettings {

    static let recogniserKey = "recogniser"
    /// Kept the way the Mac keeps it: what is saved is that the full stop is left off.
    static let fullStopKey = "dropsFinalFullStop"
    /// The shipped rule that leaves the full stop off the end; `rules/default.yaml`.
    public static let fullStopRule = "punctuation.final-full-stop"
    /// The shipped rules that take out what is said while thinking and is no part of the
    /// sentence: 嗯 and 呃, and a word said twice while looking for the next one.
    ///
    /// **Always asked for on the phone, with no switch**, at the user's word on
    /// 2026-12-28: what is said to a phone is short, and they want it as it would have
    /// been written. The Mac has a switch for the same three. A person's own rule file
    /// still has the last word: a `disable:` there switches one off.
    ///
    /// They are the core's `Rule.fillers`, written out again because the keyboard links
    /// this target and must link nothing else of the package. A test holds the two to
    /// each other.
    public static let fillerRules = [
        "fillers.hesitation-clause", "fillers.hesitation-inside", "fillers.repeated-word",
    ]
    static let takenBackKey = "modelTakenBack"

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
            // A person has chosen, either one: what the app did by itself is over.
            defaults.removeObject(forKey: Self.takenBackKey)
        }
    }

    /// The model was chosen, and the app took the choice back because the last load of
    /// it was the app's end. Said where the recogniser is chosen, until a person
    /// chooses again; saved for nobody else. Never true with the model chosen, however
    /// it came to be.
    public var wasTakenBack: Bool {
        defaults.bool(forKey: Self.takenBackKey) && recogniser == .builtIn
    }

    /// At launch, before anything is asked of the model: if the mark of a load is there,
    /// the last run ended inside one, and the model is not loaded again by itself.
    ///
    /// The model is loaded whenever the app comes to the screen. A load that ends the
    /// app would end it at every opening, and nobody could get as far as choosing the
    /// built-in recogniser. So the choice goes back to that one, saved, and stays there
    /// until a person chooses the model again, which is them saying to try.
    ///
    /// The mark is taken away either way. With the built-in recogniser chosen already
    /// there is nothing to take back.
    ///
    /// - Returns: whether the choice was taken back just now.
    @discardableResult
    public func takeBack(after mark: LoadMark) -> Bool {
        guard mark.isThere else { return false }
        mark.clear()
        guard recogniser == .model else { return false }
        recogniser = .builtIn
        // After the choice, which takes this away whenever it is set.
        defaults.set(true, forKey: Self.takenBackKey)
        return true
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

    /// The shipped rules the phone asks for, for `Pipeline.load(enabledRules:)`: the
    /// three it always does, and the one a person chose.
    public var enabledRules: [String] {
        Self.fillerRules + (endsWithFullStop ? [] : [Self.fullStopRule])
    }
}
