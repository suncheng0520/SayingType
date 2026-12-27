import Foundation

/// For drawing the screens in the simulator, which has no recogniser to hear with and
/// nobody to answer the system's questions.
///
/// Launch arguments, read only in a debug build; a release build answers nil to all of
/// them. `-SayingTypeDemoText "…"` puts a sentence through the pipeline as if it had been
/// heard, and asks the system nothing. `-SayingTypeDemoScreen keyboard` opens the page
/// about the keyboard, `typing` opens it with the field to try the keyboard in already
/// taking the keys, and `facts` opens the test facts at the foot of the main screen.
///
/// For teaching a word, with `-SayingTypeDemoHeard "…" -SayingTypeDemoMeant "…"` beside
/// the sentence: `-SayingTypeDemoScreen teach` opens the form on that sentence with the
/// two fields filled in, `kept` keeps the lesson as a press of 加入字典 would, which
/// writes it in the simulator's own folder, `forgot` takes it back as a swipe in the
/// list would, and `taught` opens the list of what has been taught. With `teach`,
/// `-SayingTypeDemoSelect "4,3"` selects three characters of the sentence from the
/// fifth, as a finger would, which is the only way here to see the selection reach its
/// field: nothing presses the glass of a simulator. And `-SayingTypeDemoPress keep`
/// presses the form's 加入字典 at the first change of a field, which with a selection
/// is while the try that waits for the typing to stop is still owed: the only way here
/// to run what the button runs.
enum Demo {
    static var text: String? { value("SayingTypeDemoText") }
    static var screen: String? { value("SayingTypeDemoScreen") }
    static var heard: String? { value("SayingTypeDemoHeard") }
    static var meant: String? { value("SayingTypeDemoMeant") }
    static var pressesKeep: Bool { value("SayingTypeDemoPress") == "keep" }

    /// Where a selection begins and how long it is, in UTF-16 units.
    static var selection: NSRange? {
        guard let parts = value("SayingTypeDemoSelect")?.split(separator: ","),
            parts.count == 2, let start = Int(parts[0]), let length = Int(parts[1])
        else { return nil }
        return NSRange(location: start, length: length)
    }

    private static func value(_ key: String) -> String? {
        #if DEBUG
            return UserDefaults.standard.string(forKey: key)
        #else
            return nil
        #endif
    }
}
