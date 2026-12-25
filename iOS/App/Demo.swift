import Foundation

/// For drawing the screens in the simulator, which has no recogniser to hear with and
/// nobody to answer the system's questions.
///
/// Launch arguments, read only in a debug build; a release build answers nil to all of
/// them. `-SayingTypeDemoText "…"` puts a sentence through the pipeline as if it had been
/// heard, and asks the system nothing. `-SayingTypeDemoScreen keyboard` opens the page
/// about the keyboard, and `typing` opens it with the field to try the keyboard in already
/// taking the keys. `-SayingTypeDemoHandoff YES` leaves the demo sentence for the keyboard,
/// which is how to see, with nobody to press the button, whether the two programs find
/// the same folder.
enum Demo {
    static var text: String? { value("SayingTypeDemoText") }
    static var screen: String? { value("SayingTypeDemoScreen") }
    static var handsOver: Bool { value("SayingTypeDemoHandoff") != nil }

    private static func value(_ key: String) -> String? {
        #if DEBUG
            return UserDefaults.standard.string(forKey: key)
        #else
            return nil
        #endif
    }
}
