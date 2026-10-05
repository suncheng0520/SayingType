import AppKit
import Carbon.HIToolbox
import Foundation

/// A global key that starts recording when pressed and stops when released.
///
/// Push-to-talk needs both edges, which rules most of the obvious options out.
/// `NSEvent.addGlobalMonitorForEvents` sees key-down for other applications but not the
/// release in a usable way, and a `CGEventTap` needs Input Monitoring and can be silently
/// disabled by the system under load. Carbon's `RegisterEventHotKey` delivers pressed and
/// released, works while any application is in front, survives Secure Input, and needs no
/// permission at all. It is old, and it is the right tool.
///
/// Its one limit is that the shortcut must include a modifier and a key. A modifier held on
/// its own, such as right Option, cannot be registered this way and would need an event tap.
/// That is a later refinement, noted in the backlog, not a gap in the MVP.
@MainActor
public final class PushToTalkHotkey {

    public struct Shortcut: Sendable, Equatable {
        /// A virtual key code, for example `kVK_Space`.
        public var keyCode: UInt32
        /// Carbon modifier mask: `cmdKey`, `optionKey`, `controlKey`, `shiftKey`.
        public var modifiers: UInt32

        public init(keyCode: UInt32, modifiers: UInt32) {
            self.keyCode = keyCode
            self.modifiers = modifiers
        }

        /// Right Option plus Space. Two keys, both reachable by the right hand without the
        /// hand leaving the keyboard, and not taken by macOS.
        ///
        /// The three-key chord this replaced was chosen for push-to-talk, where the hand
        /// stays down for the whole sentence and the awkwardness is paid once per press.
        /// With a toggle it is paid twice per sentence for no benefit, and a chord that is
        /// "not quite comfortable" is a tax on the thing the product exists to do.
        public static let `default` = Shortcut(
            keyCode: UInt32(kVK_Space),
            modifiers: UInt32(optionKey)
        )

        /// Escape, with no modifiers, used to abandon a recording in progress.
        ///
        /// Registered only while recording. A global Escape would be intolerable, since
        /// Escape means "get me out of this" in every application on the machine; held for
        /// the seconds a dictation lasts it means exactly that and nothing else.
        public static let escape = Shortcut(keyCode: UInt32(kVK_Escape), modifiers: 0)

        /// The alternatives offered in the menu, easiest first.
        ///
        /// Bare function keys are included because they are the only genuinely one-key
        /// options Carbon can register. F13 upward are safest, having no system meaning, but
        /// they are missing from most laptop keyboards; F5 is present on every keyboard and
        /// may need "Use F1, F2, etc. as standard function keys" turned on.
        public static let offered: [(shortcut: Shortcut, title: String)] = [
            (Shortcut(keyCode: UInt32(kVK_Space), modifiers: UInt32(optionKey)), "⌥Space"),
            (
                Shortcut(keyCode: UInt32(kVK_Space), modifiers: UInt32(controlKey | optionKey)),
                "⌃⌥Space"
            ),
            (Shortcut(keyCode: UInt32(kVK_F5), modifiers: 0), "F5"),
            (Shortcut(keyCode: UInt32(kVK_F13), modifiers: 0), "F13"),
        ]

        public var description: String {
            var parts: [String] = []
            if modifiers & UInt32(controlKey) != 0 { parts.append("⌃") }
            if modifiers & UInt32(optionKey) != 0 { parts.append("⌥") }
            if modifiers & UInt32(shiftKey) != 0 { parts.append("⇧") }
            if modifiers & UInt32(cmdKey) != 0 { parts.append("⌘") }
            switch Int(keyCode) {
            case kVK_Space: parts.append("Space")
            case kVK_F5: parts.append("F5")
            case kVK_F13: parts.append("F13")
            case kVK_Escape: parts.append("Esc")
            default: parts.append("key \(keyCode)")
            }
            return parts.joined()
        }
    }

    public enum HotkeyError: Error, CustomStringConvertible {
        case registrationFailed(OSStatus)

        public var description: String {
            switch self {
            case .registrationFailed(let status):
                "could not register the push-to-talk shortcut (OSStatus \(status)); "
                    + "another application probably has it"
            }
        }
    }

    // `nonisolated(unsafe)` so that `deinit`, which Swift 6 runs outside the actor, can
    // still release them. Leaving a global hotkey registered after the object is gone would
    // take the shortcut away from the whole system until the process exits. Access is safe
    // because everything else touching these runs on the main actor, and `deinit` only runs
    // when nothing else holds a reference.
    private nonisolated(unsafe) var hotKeyRef: EventHotKeyRef?
    private nonisolated(unsafe) var handlerRef: EventHandlerRef?
    fileprivate let signature: OSType = 0x5354_5950  // 'STYP'
    /// Distinguishes this registration from any other the app holds. Carbon identifies a
    /// hot key by signature and id together, so two instances sharing both would collide.
    fileprivate let identifierNumber: UInt32

    public init(id: UInt32 = 1) {
        self.identifierNumber = id
    }

    private var onPress: (@MainActor () -> Void)?
    private var onRelease: (@MainActor () -> Void)?

    public private(set) var shortcut: Shortcut?
    public private(set) var isHeld = false
    private var lastPressAt: TimeInterval = 0

    /// Presses closer together than this are the keyboard repeating, not a person pressing
    /// twice. Carbon repeats at roughly 30 ms; the fastest deliberate double press is well
    /// over 100.
    private static let repeatWindow: TimeInterval = 0.12

    deinit {
        if let hotKeyRef { UnregisterEventHotKey(hotKeyRef) }
        if let handlerRef { RemoveEventHandler(handlerRef) }
    }

    /// Registers the shortcut. Call `unregister` before registering a different one.
    public func register(
        _ shortcut: Shortcut = .default,
        onPress: @escaping @MainActor () -> Void,
        onRelease: @escaping @MainActor () -> Void
    ) throws {
        unregister()
        self.onPress = onPress
        self.onRelease = onRelease

        var events = [
            EventTypeSpec(
                eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed)),
            EventTypeSpec(
                eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyReleased)),
        ]

        let context = Unmanaged.passUnretained(self).toOpaque()
        var handler: EventHandlerRef?
        let installed = InstallEventHandler(
            GetEventDispatcherTarget(),
            { _, event, userData in
                guard let event, let userData else { return noErr }
                let owner = Unmanaged<PushToTalkHotkey>.fromOpaque(userData).takeUnretainedValue()
                let kind = GetEventKind(event)

                // Which hot key fired. This handler is installed on the application-wide
                // dispatcher target, so it receives every hot-key event the process has
                // registered, not only this instance's. Without this check a second
                // registration runs the first one's callbacks as well: pressing the
                // dictation key also ran the cancel key's handler, so a dictation could not
                // be stopped, only cancelled.
                var firing = EventHotKeyID()
                let read = GetEventParameter(
                    event,
                    EventParamName(kEventParamDirectObject),
                    EventParamType(typeEventHotKeyID),
                    nil,
                    MemoryLayout<EventHotKeyID>.size,
                    nil,
                    &firing
                )
                guard read == noErr else { return noErr }
                guard
                    firing.signature == owner.signature,
                    firing.id == owner.identifierNumber
                else { return noErr }

                // The Carbon handler runs on the main run loop, but the compiler cannot know
                // that from a C callback, so the hop is made explicit.
                MainActor.assumeIsolated {
                    switch Int(kind) {
                    case kEventHotKeyPressed: owner.handlePress()
                    case kEventHotKeyReleased: owner.handleRelease()
                    default: break
                    }
                }
                return noErr
            },
            events.count,
            &events,
            context,
            &handler
        )
        guard installed == noErr else { throw HotkeyError.registrationFailed(installed) }
        handlerRef = handler

        var reference: EventHotKeyRef?
        let identifier = EventHotKeyID(signature: signature, id: identifierNumber)
        let registered = RegisterEventHotKey(
            shortcut.keyCode,
            shortcut.modifiers,
            identifier,
            GetEventDispatcherTarget(),
            0,
            &reference
        )
        guard registered == noErr else {
            RemoveEventHandler(handler)
            handlerRef = nil
            throw HotkeyError.registrationFailed(registered)
        }
        hotKeyRef = reference
        self.shortcut = shortcut
    }

    public func unregister() {
        if let hotKeyRef {
            UnregisterEventHotKey(hotKeyRef)
            self.hotKeyRef = nil
        }
        if let handlerRef {
            RemoveEventHandler(handlerRef)
            self.handlerRef = nil
        }
        shortcut = nil
        isHeld = false
        lastPressAt = 0
    }

    private func handlePress() {
        // Timed rather than latched. Suppressing on `isHeld` alone meant that one missing
        // key-up — and key-up is not guaranteed to arrive — wedged the flag true and
        // silently swallowed every press after it, which presents as the shortcut having
        // died. A time window cannot wedge: it reopens on its own.
        let now = ProcessInfo.processInfo.systemUptime
        guard now - lastPressAt > Self.repeatWindow else { return }
        lastPressAt = now
        isHeld = true
        onPress?()
    }

    private func handleRelease() {
        guard isHeld else { return }
        isHeld = false
        onRelease?()
    }
}
