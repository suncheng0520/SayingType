import AppKit
import ApplicationServices
import Carbon.HIToolbox
import Foundation
import Testing

@testable import SayingTypePlatform

/// What is done with what an application says about its keyboard focus, which is often
/// nothing.
///
/// This was reported by a person before it was tested: "some windows cannot tell where the
/// cursor is". Those windows were every application built on a browser, which name no
/// focused element until a screen reader asks, and the sentence was left on the clipboard
/// without the paste that would have put it where the cursor was.
@Suite("Where the text goes")
struct TextInserterTests {

    private typealias Target = TextInserter.Target

    private let textArea = Target(
        role: kAXTextAreaRole as String, subrole: nil, takesText: true)

    @Test("a field that takes text is written into")
    func writesIntoATextField() {
        #expect(TextInserter.plan(target: textArea, secureInput: false) == .write)
        let search = Target(
            role: kAXTextFieldRole as String, subrole: kAXSearchFieldSubrole as String,
            takesText: true)
        #expect(TextInserter.plan(target: search, secureInput: false) == .write)
    }

    @Test("an application that names no focused element is pasted into")
    func pastesWhenNothingIsNamed() {
        #expect(TextInserter.plan(target: nil, secureInput: false) == .blindPaste)
    }

    @Test("an element that is not a text field is pasted into, not refused")
    func pastesIntoWhatIsNotText() {
        // What a chat application answered with its message box in front of the person.
        let list = Target(role: kAXListRole as String, subrole: nil, takesText: false)
        #expect(TextInserter.plan(target: list, secureInput: false) == .blindPaste)
        let nameless = Target(role: nil, subrole: nil, takesText: false)
        #expect(TextInserter.plan(target: nameless, secureInput: false) == .blindPaste)
    }

    @Test("a text field that cannot be written into is pasted into")
    func pastesIntoAReadOnlyTextArea() {
        // A terminal: a text area whose selected text cannot be set.
        let terminal = Target(role: kAXTextAreaRole as String, subrole: nil, takesText: false)
        #expect(TextInserter.plan(target: terminal, secureInput: false) == .paste)
    }

    @Test("anything that takes text is written into, whatever it calls itself")
    func writesIntoWhateverTakesText() {
        let editor = Target(role: "AXWebArea", subrole: nil, takesText: true)
        #expect(TextInserter.plan(target: editor, secureInput: false) == .write)
    }

    @Test("a password field is refused, whatever else is true")
    func refusesAPasswordField() {
        let password = Target(
            role: kAXTextFieldRole as String, subrole: kAXSecureTextFieldSubrole as String,
            takesText: true)
        #expect(TextInserter.plan(target: password, secureInput: true) == .refuse)
        #expect(TextInserter.plan(target: password, secureInput: false) == .refuse)
    }

    @Test("with secure input on, nothing is pasted where nothing is known")
    func refusesBlindWhileAPasswordIsTyped() {
        #expect(TextInserter.plan(target: nil, secureInput: true) == .refuse)
        let list = Target(role: kAXListRole as String, subrole: nil, takesText: false)
        #expect(TextInserter.plan(target: list, secureInput: true) == .refuse)
        let editor = Target(role: "AXWebArea", subrole: nil, takesText: true)
        #expect(TextInserter.plan(target: editor, secureInput: true) == .refuse)
    }

    @Test("with secure input on, a field that says it is ordinary text is still used")
    func aTerminalWithSecureInputIsStillText() {
        // A terminal set to keep secure input on all day, or another application that
        // left it on: the field in front still says what it is.
        #expect(TextInserter.plan(target: textArea, secureInput: true) == .write)
        let terminal = Target(role: kAXTextAreaRole as String, subrole: nil, takesText: false)
        #expect(TextInserter.plan(target: terminal, secureInput: true) == .paste)
    }

    @Test("only a write that was seen to arrive is called verified")
    func onlyAWriteIsVerified() {
        #expect(TextInserter.Method.accessibility.isVerified)
        #expect(!TextInserter.Method.paste.isVerified)
        #expect(!TextInserter.Method.blindPaste.isVerified)
    }

    /// Asks every application that is open what has its keyboard focus and prints what
    /// would be done there. It reads roles and nothing else: no values, no titles, no
    /// text. Needs Accessibility for whatever runs the tests, and says so if it has none.
    ///
    /// `SAYINGTYPE_FOCUS=1 ./Scripts/test.sh --filter TextInserterTests`
    @Test(
        "says what it would do in every application that is open",
        .enabled(if: ProcessInfo.processInfo.environment["SAYINGTYPE_FOCUS"] != nil))
    func survey() {
        guard AXIsProcessTrusted() else {
            print("no survey: whatever ran the tests has not been given Accessibility")
            return
        }
        let secureInput = IsSecureEventInputEnabled()
        print("secure input: \(secureInput)")
        for app in NSWorkspace.shared.runningApplications
        where app.activationPolicy == .regular {
            let asked = TextInserter.focusedElement(ofApplication: app.processIdentifier)
            let target = asked.element.map(TextInserter.describe)
            let plan = TextInserter.plan(target: target, secureInput: secureInput)
            let name = (app.bundleIdentifier ?? "?")
                .padding(toLength: 40, withPad: " ", startingAt: 0)
            let focus = (target.map { $0.role ?? "no role" } ?? (asked.wasBusy ? "busy" : "none"))
                .padding(toLength: 16, withPad: " ", startingAt: 0)
            print("\(name) \(focus) \(plan)")
        }
    }
}
