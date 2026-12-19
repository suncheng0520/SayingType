import AppKit
import ApplicationServices
import Carbon.HIToolbox
import Foundation
import os

/// Puts text at the insertion point of whatever application is in front.
///
/// There is no single way to do this that works everywhere, so there is a chain, tried in
/// order and verified where it can be.
///
/// The Accessibility route writes into the focused element directly. It is the good one: no
/// keystrokes, no pasteboard, nothing for the user to notice. But several applications
/// accept the write and then do nothing, which is why this code reads the value back
/// instead of trusting the API's success return.
///
/// The fallback puts the text on the pasteboard and sends command-V. It works almost
/// everywhere, and it is what makes dictating into a code editor possible. Its cost is that
/// it disturbs the pasteboard, so the previous contents are saved and restored.
///
/// Pasting does not wait to be told where the insertion point is. It used to: an
/// application that would not say which of its elements had keyboard focus was reported as
/// having none, and the sentence went to the clipboard for the person to paste by hand.
/// That is every Electron application, which build no accessibility tree until a screen
/// reader asks for one: a note-taking app, a code editor, a chat window, each with the
/// cursor blinking in it. Command-V goes where the keyboard goes whether or not anything
/// can be asked about the place, so `plan` only decides whether there is a reason not to.
///
/// Synthesising the characters as keystrokes is deliberately not in the chain. It cannot
/// type Chinese reliably, which makes it useless for this product.
public enum TextInserter {

    public enum InsertionError: Error, CustomStringConvertible {
        case notTrusted
        case secureField
        case everyMethodFailed

        public var description: String {
            switch self {
            case .notTrusted:
                "Accessibility access has not been granted, so text cannot be inserted"
            case .secureField:
                "a password is being typed; SayingType will not type into it"
            case .everyMethodFailed:
                "the text could be neither written into the focused field nor pasted"
            }
        }
    }

    public enum Method: String, Sendable {
        /// Written into the focused field, and seen to have arrived.
        case accessibility
        /// Pasted into a field that said it holds text.
        case paste
        /// Pasted with nothing known about what has the keyboard.
        case blindPaste

        /// Whether the text was seen to arrive. A paste is sent and not seen.
        public var isVerified: Bool { self == .accessibility }
    }

    private static let log = Logger(subsystem: "dev.sayingtype.SayingType", category: "insert")

    /// Inserts text, returning which method was used.
    @discardableResult
    public static func insert(_ text: String) throws -> Method {
        guard !text.isEmpty else { return .accessibility }
        guard AXIsProcessTrusted() else { throw InsertionError.notTrusted }

        let element = focusedElement()
        let target = element.map(describe)
        let plan = plan(target: target, secureInput: IsSecureEventInputEnabled())
        // Which application and what kind of element, never what was said. This is what
        // there is to go on when someone reports that one window takes no text.
        let app = frontmostApplication ?? "unknown"
        let focus = target?.role ?? "none"

        var method: Method?
        switch plan {
        case .refuse:
            log.notice(
                "refused: a password field, in \(app, privacy: .public), focus \(focus, privacy: .public)"
            )
            throw InsertionError.secureField
        case .write:
            if let element, insertViaAccessibility(text, into: element) {
                method = .accessibility
            } else if insertViaPaste(text) {
                method = .paste
            }
        case .paste:
            if insertViaPaste(text) { method = .paste }
        case .blindPaste:
            if insertViaPaste(text) { method = .blindPaste }
        }

        guard let method else {
            log.error(
                "not inserted in \(app, privacy: .public), focus \(focus, privacy: .public)")
            throw InsertionError.everyMethodFailed
        }
        log.notice(
            "inserted by \(method.rawValue, privacy: .public) in \(app, privacy: .public), focus \(focus, privacy: .public)"
        )
        return method
    }

    // MARK: - Deciding

    /// What an element says about itself. Never what is in it.
    struct Target: Equatable {
        var role: String?
        var subrole: String?
        /// Whether its selected text can be set, which is how text is written into it.
        var takesText: Bool

        /// Whether it calls itself a place for text.
        var saysItHoldsText: Bool {
            role == (kAXTextAreaRole as String) || role == (kAXTextFieldRole as String)
                || role == (kAXComboBoxRole as String)
        }
    }

    enum Plan: Equatable {
        /// A password may be being typed.
        case refuse
        /// Write into the element, and paste if nothing arrives.
        case write
        /// The element holds text and will not be written into, so paste.
        case paste
        /// Nothing useful is known about what has the keyboard, so paste.
        case blindPaste
    }

    /// What to do with what is known, which is sometimes nothing.
    ///
    /// The only reason not to insert is a password, and there are two ways to know of one.
    /// A field that says it is a secure field is one. And the system turns secure input on
    /// while a password is being typed, in native applications and in browsers and the
    /// applications built from them alike, which is the only sign there is when the
    /// application will not describe its fields. With secure input on, text goes only into
    /// a field that says it is an ordinary one: a terminal that keeps secure input on all
    /// day is still a text area that says so.
    ///
    /// - Parameters:
    ///   - target: the element with keyboard focus, or nil when the application named none.
    ///   - secureInput: whether the system's secure event input is on.
    static func plan(target: Target?, secureInput: Bool) -> Plan {
        guard let target else { return secureInput ? .refuse : .blindPaste }
        if target.subrole == (kAXSecureTextFieldSubrole as String) { return .refuse }
        if secureInput, !target.saysItHoldsText { return .refuse }
        if target.takesText { return .write }
        return target.saysItHoldsText ? .paste : .blindPaste
    }

    // MARK: - Finding the target

    /// The element with keyboard focus, or nil when no route finds one.
    ///
    /// Asking the system-wide element is the direct route and it is not reliable on its own.
    /// It returns nothing for applications that answer slowly, and for several that never
    /// answer that query at all while answering the same question perfectly well when it is
    /// put to the application rather than to the system.
    ///
    /// So there are three routes, cheapest first, and one more try when the application
    /// was too busy to answer: this runs a moment after the key was released, and an
    /// application that missed the first query is usually ready for the second. One that
    /// answered that it has nothing to name is not asked again. It will say the same.
    static func focusedElement() -> AXUIElement? {
        // The default messaging timeout is long enough that one unresponsive application
        // would stall dictation. Half a second is past any healthy answer.
        AXUIElementSetMessagingTimeout(AXUIElementCreateSystemWide(), 0.5)

        var asked = lookUpFocus()
        if asked.element == nil, asked.wasBusy {
            Thread.sleep(forTimeInterval: 0.12)
            asked = lookUpFocus()
        }
        return asked.element
    }

    private static func lookUpFocus() -> (element: AXUIElement?, wasBusy: Bool) {
        let system = AXUIElementCreateSystemWide()

        // 1. What the system believes has focus.
        if let element = copyElement(from: system, kAXFocusedUIElementAttribute).element {
            return (element, false)
        }
        // 2. Ask the focused application itself. Several applications answer this and not
        //    the one above.
        if let app = copyElement(from: system, kAXFocusedApplicationAttribute).element,
            let element = copyElement(from: app, kAXFocusedUIElementAttribute).element
        {
            return (element, false)
        }
        // 3. Build the application element from the frontmost process. This reaches an
        //    application that will not report itself as focused, which happens while a panel
        //    or a sheet is on screen.
        guard let pid = NSWorkspace.shared.frontmostApplication?.processIdentifier else {
            return (nil, false)
        }
        return focusedElement(ofApplication: pid)
    }

    /// The element one application says has its keyboard focus, and whether it failed to
    /// answer at all, as opposed to answering that there is none it can name.
    static func focusedElement(
        ofApplication pid: pid_t
    ) -> (element: AXUIElement?, wasBusy: Bool) {
        let app = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(app, 0.5)
        let asked = copyElement(from: app, kAXFocusedUIElementAttribute)
        return (asked.element, asked.status == .cannotComplete)
    }

    private static func copyElement(
        from element: AXUIElement,
        _ attribute: String
    ) -> (element: AXUIElement?, status: AXError) {
        var value: CFTypeRef?
        let status = AXUIElementCopyAttributeValue(element, attribute as CFString, &value)
        guard status == .success, let value, CFGetTypeID(value) == AXUIElementGetTypeID()
        else { return (nil, status) }
        return ((value as! AXUIElement), status)
    }

    /// Reads what an element says it is.
    static func describe(_ element: AXUIElement) -> Target {
        var takesText: DarwinBoolean = false
        let answered = AXUIElementIsAttributeSettable(
            element, kAXSelectedTextAttribute as CFString, &takesText)
        return Target(
            role: string(of: element, kAXRoleAttribute),
            subrole: string(of: element, kAXSubroleAttribute),
            takesText: answered == .success && takesText.boolValue
        )
    }

    private static func string(of element: AXUIElement, _ attribute: String) -> String? {
        var value: CFTypeRef?
        guard
            AXUIElementCopyAttributeValue(element, attribute as CFString, &value) == .success
        else { return nil }
        return value as? String
    }

    /// Bundle identifier of the application in front, for per-app profiles.
    public static var frontmostApplication: String? {
        NSWorkspace.shared.frontmostApplication?.bundleIdentifier
    }

    // MARK: - Accessibility

    /// Replaces the selection, then reads the value back to see whether anything happened.
    static func insertViaAccessibility(_ text: String, into element: AXUIElement) -> Bool {
        let before = stringValue(of: element)

        let status = AXUIElementSetAttributeValue(
            element,
            kAXSelectedTextAttribute as CFString,
            text as CFTypeRef
        )
        guard status == .success else { return false }

        // Several applications return success and change nothing. Reading back is the only
        // way to tell, and getting this wrong means text silently vanishing.
        guard let after = stringValue(of: element) else {
            // The element will not report its value, so there is nothing to verify against.
            // Treat the API's word as good enough rather than pasting on top of a write that
            // may well have worked.
            return true
        }
        if let before, after == before {
            // Nothing moved, so the write really was ignored. Fall back to pasting.
            return false
        }
        // Something changed. Treat that as done even when the new value does not contain the
        // text verbatim, because a partial insertion is the one case where pasting as well
        // would duplicate what the person said. A short or mangled result is visible in the
        // result panel and can be corrected from there; silently typing the sentence twice
        // is not something they could untangle.
        return true
    }

    static func stringValue(of element: AXUIElement) -> String? {
        var value: CFTypeRef?
        guard
            AXUIElementCopyAttributeValue(element, kAXValueAttribute as CFString, &value)
                == .success
        else { return nil }
        return value as? String
    }

    // MARK: - Paste

    /// Puts the text on the pasteboard, sends command-V, and puts the pasteboard back.
    ///
    /// The restore is deliberately delayed. The target application reads the pasteboard
    /// asynchronously after the keystroke arrives, so restoring immediately would hand it
    /// the old contents and paste the wrong thing.
    static func insertViaPaste(_ text: String) -> Bool {
        let pasteboard = NSPasteboard.general
        let saved = snapshot(of: pasteboard)

        pasteboard.clearContents()
        guard pasteboard.setString(text, forType: .string) else {
            restore(saved, to: pasteboard)
            return false
        }

        guard postCommandV() else {
            restore(saved, to: pasteboard)
            return false
        }

        let changeCount = pasteboard.changeCount
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) {
            // If something else has written to the pasteboard since, leave it alone: the
            // user's clipboard now belongs to whatever wrote last, not to us.
            guard NSPasteboard.general.changeCount == changeCount else { return }
            restore(saved, to: NSPasteboard.general)
        }
        return true
    }

    /// Everything currently on the pasteboard, across all its types, so that restoring does
    /// not quietly turn a copied image into plain text.
    static func snapshot(of pasteboard: NSPasteboard) -> [[NSPasteboard.PasteboardType: Data]] {
        (pasteboard.pasteboardItems ?? []).map { item in
            var contents: [NSPasteboard.PasteboardType: Data] = [:]
            for type in item.types {
                if let data = item.data(forType: type) { contents[type] = data }
            }
            return contents
        }
    }

    static func restore(
        _ snapshot: [[NSPasteboard.PasteboardType: Data]],
        to pasteboard: NSPasteboard
    ) {
        pasteboard.clearContents()
        guard !snapshot.isEmpty else { return }
        let items = snapshot.map { contents -> NSPasteboardItem in
            let item = NSPasteboardItem()
            for (type, data) in contents { item.setData(data, forType: type) }
            return item
        }
        pasteboard.writeObjects(items)
    }

    /// Posts command-V to whatever has focus.
    static func postCommandV() -> Bool {
        guard CGPreflightPostEventAccess() else { return false }
        guard let source = CGEventSource(stateID: .combinedSessionState) else { return false }

        let v: CGKeyCode = 9  // kVK_ANSI_V
        guard let down = CGEvent(keyboardEventSource: source, virtualKey: v, keyDown: true),
            let up = CGEvent(keyboardEventSource: source, virtualKey: v, keyDown: false)
        else { return false }

        down.flags = .maskCommand
        up.flags = .maskCommand
        down.post(tap: .cgAnnotatedSessionEventTap)
        up.post(tap: .cgAnnotatedSessionEventTap)
        return true
    }
}
