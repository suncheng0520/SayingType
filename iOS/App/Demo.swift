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
///
/// For the model a person may choose, which does not run in a simulator:
/// `-SayingTypeDemoModel answers` stands something in for it that writes the sentence;
/// `silent`, `refuses`, `hangs`, `slow`, `loading` and `broken` stand in one that does
/// what its name says. With any of them the sentence is not put on the screen as it is:
/// it is "said", as three seconds of silence made here, so that who writes it is
/// decided as it would be on a phone, and a stand-in for the built-in recogniser writes
/// it when the model does not. `-SayingTypeDemoSeconds 20` makes the silence that long.
/// `-SayingTypeDemoMemory 2000` is what the phone is said to leave the app, in
/// megabytes, where a simulator says nothing.
///
/// **Whether the model's files are there is not one of these.** It is looked for as on
/// a phone, in the simulator's own models folder, and the files are read and held to
/// the real table: whoever photographs puts them there, or parts of them, or nothing.
/// `-SayingTypeDemoCheckSeconds 30` makes reading them take that much longer, so that
/// the moment can be photographed.
///
/// `-SayingTypeDemoScreen recogniser` opens the sheet where the recogniser is chosen,
/// `notices` the licences from it, and `delete` the question that deleting the model
/// asks. With the sheet open, `-SayingTypeDemoPress choose` chooses the model a second
/// and a half later, as a press on its row would, and `-SayingTypeDemoPress delete`
/// deletes its files as a yes to that question would: both are saved and done for
/// real, in the simulator's own folders. `-SayingTypeDemoNote model` opens an explanation as a press of its mark would:
/// `model` and `fullStop` in the sheet, `standby` on the main screen, and more than one
/// with commas between. What was chosen
/// is not one of these: it is the app's own saved setting, which a launch argument can
/// state like any other, `-recogniser qwen3-asr-0.6b` and `-dropsFinalFullStop YES`.
///
/// For a trip (`Trip`), which a keyboard begins: `-SayingTypeDemoWindow pretend` says
/// the small window goes up where a simulated iPhone has none, and puts nothing on the
/// screen. A simulator build listens to nothing whatever is asked of it (`Microphone`),
/// and with `-SayingTypeDemoText` its sentences are written by a stand-in. These two
/// can be set for every program in the simulator, since the keyboard starts the app
/// with no arguments: `xcrun simctl spawn booted defaults write -g SayingTypeDemoText …`.
///
/// **A simulator's record never names the app the keyboard is in**: it says nobody,
/// and then this app, cold or warm (`docs/measurements.md` section 71). So nothing
/// after "which app" could be tried there. `-SayingTypeDemoHost com.apple.Preferences`
/// stands in for the record's answer, in a simulator's debug build and nowhere else,
/// and only when the keyboard gave its number: the two ways back, the keyboard that
/// takes the recording and the sentence it types are then the real ones.
/// `-SayingTypeDemoWay address` says the call by identifier is missing, so that the
/// second way, by the other app's address, is the one tried.
enum Demo {
    static var text: String? { value("SayingTypeDemoText") }
    static var screen: String? { value("SayingTypeDemoScreen") }
    static var heard: String? { value("SayingTypeDemoHeard") }
    static var meant: String? { value("SayingTypeDemoMeant") }
    static var pressesKeep: Bool { press == "keep" }
    static var press: String? { value("SayingTypeDemoPress") }
    static var model: String? { value("SayingTypeDemoModel") }
    static var memoryLeft: Int? { value("SayingTypeDemoMemory").flatMap { Int($0) } }
    static var note: String? { value("SayingTypeDemoNote") }
    static var pretendsWindow: Bool { value("SayingTypeDemoWindow") == "pretend" }
    static var host: String? { value("SayingTypeDemoHost") }
    static var way: String? { value("SayingTypeDemoWay") }
    /// Seconds added to the reading of the model's files.
    static var checkSeconds: Double {
        min(max(value("SayingTypeDemoCheckSeconds").flatMap { Double($0) } ?? 0, 0), 120)
    }

    /// Silence, for a stand-in to be given: nothing here listens.
    static var sound: [Float] {
        let seconds = value("SayingTypeDemoSeconds").flatMap { Double($0) } ?? 3
        return [Float](repeating: 0, count: Int(16_000 * min(max(seconds, 1), 120)))
    }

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
