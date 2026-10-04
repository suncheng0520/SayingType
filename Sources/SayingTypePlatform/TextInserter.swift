import AppKit
import ApplicationServices
import Foundation

/// Puts text at the insertion point of whatever application is in front.
///
/// There is no single way to do this that works everywhere, so there is a chain, tried in
/// order and verified at each step.
///
/// The Accessibility route writes into the focused element directly. It is the good one: no
/// keystrokes, no pasteboard, nothing for the user to notice. But several applications,
/// Electron ones in particular, accept the write and then do nothing, which is why this code
/// reads the value back instead of trusting the API's success return.
///
/// The fallback puts the text on the pasteboard and sends command-V. It works almost
/// everywhere, including Electron, and it is what makes dictating into a code editor
/// possible. Its cost is that it disturbs the pasteboard, so the previous contents are saved
/// and restored.
///
/// Synthesising the characters as keystrokes is deliberately not in the chain. It cannot
/// type Chinese reliably, which makes it useless for this product.
public enum TextInserter {

    public enum InsertionError: Error, CustomStringConvertible {
        case notTrusted
        case noFocusedElement
        case secureField
        case everyMethodFailed

        public var description: String {
            switch self {
            case .notTrusted:
                "Accessibility access has not been granted, so text cannot be inserted"
            case .noFocusedElement:
                "nothing in the frontmost application has keyboard focus"
            case .secureField:
                "the focused field is a password field; SayingType will not type into it"
            case .everyMethodFailed:
                "the frontmost application accepted neither direct insertion nor a paste"
            }
        }
    }

    public enum Method: String, Sendable {
        case accessibility
        case paste
    }

    /// Inserts text, returning which method worked.
    @discardableResult
    public static func insert(_ text: String) throws -> Method {
        guard !text.isEmpty else { return .accessibility }
        guard AXIsProcessTrusted() else { throw InsertionError.notTrusted }

        let element = try focusedElement()
        if isSecure(element) { throw InsertionError.secureField }

        if insertViaAccessibility(text, into: element) { return .accessibility }
        if insertViaPaste(text) { return .paste }
        throw InsertionError.everyMethodFailed
    }

    // MARK: - Finding the target

    /// The element with keyboard focus.
    ///
    /// Asking the system-wide element is the direct route and it is not reliable on its own.
    /// It returns nothing for applications that answer slowly, and for several that never
    /// answer that query at all while answering the same question perfectly well when it is
    /// put to the application rather than to the system. Asking only the system-wide element
    /// is why dictating into a perfectly ordinary text field sometimes reported that nothing
    /// had focus.
    ///
    /// So there are three routes, cheapest first, and a single retry around the lot. The
    /// retry is for the timing rather than the route: this runs a second or more after the
    /// key was released, and an application busy enough to miss the first query is usually
    /// ready by the second.
    public static func focusedElement() throws -> AXUIElement {
        // The default messaging timeout is long enough that one unresponsive application
        // would stall dictation. Half a second is past any healthy answer.
        AXUIElementSetMessagingTimeout(AXUIElementCreateSystemWide(), 0.5)

        if let element = lookUpFocus() { return element }
        Thread.sleep(forTimeInterval: 0.12)
        if let element = lookUpFocus() { return element }
        throw InsertionError.noFocusedElement
    }

    private static func lookUpFocus() -> AXUIElement? {
        let system = AXUIElementCreateSystemWide()

        // 1. What the system believes has focus.
        if let element = copyElement(from: system, kAXFocusedUIElementAttribute) {
            return element
        }
        // 2. Ask the focused application itself. Several applications answer this and not
        //    the one above.
        if let app = copyElement(from: system, kAXFocusedApplicationAttribute),
            let element = copyElement(from: app, kAXFocusedUIElementAttribute)
        {
            return element
        }
        // 3. Build the application element from the frontmost process. This reaches an
        //    application that will not report itself as focused, which happens while a panel
        //    or a sheet is on screen.
        if let pid = NSWorkspace.shared.frontmostApplication?.processIdentifier {
            let app = AXUIElementCreateApplication(pid)
            AXUIElementSetMessagingTimeout(app, 0.5)
            if let element = copyElement(from: app, kAXFocusedUIElementAttribute) {
                return element
            }
        }
        return nil
    }

    private static func copyElement(
        from element: AXUIElement,
        _ attribute: String
    ) -> AXUIElement? {
        var value: CFTypeRef?
        guard
            AXUIElementCopyAttributeValue(element, attribute as CFString, &value) == .success,
            let value
        else { return nil }
        guard CFGetTypeID(value) == AXUIElementGetTypeID() else { return nil }
        return (value as! AXUIElement)
    }

    /// Whether the element is a password field.
    ///
    /// The subrole check only speaks for native fields. A web or Electron password field may
    /// have no subrole at all, so an element that will not say what it is gets treated as
    /// secure rather than as safe. Refusing to type into an ordinary field is a small
    /// annoyance; typing a dictated sentence into a password box is not.
    public static func isSecure(_ element: AXUIElement) -> Bool {
        var subrole: CFTypeRef?
        let status = AXUIElementCopyAttributeValue(
            element,
            kAXSubroleAttribute as CFString,
            &subrole
        )
        guard status == .success, let value = subrole as? String else {
            return !hasTextRole(element)
        }
        return value == (kAXSecureTextFieldSubrole as String)
    }

    private static func hasTextRole(_ element: AXUIElement) -> Bool {
        var role: CFTypeRef?
        guard
            AXUIElementCopyAttributeValue(element, kAXRoleAttribute as CFString, &role)
                == .success,
            let value = role as? String
        else { return false }
        return value == (kAXTextAreaRole as String) || value == (kAXTextFieldRole as String)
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
