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

        /// Control-Option-Space. Chosen because it is held comfortably with one hand, is not
        /// taken by macOS, and does not collide with the input-source switcher.
        public static let `default` = Shortcut(
            keyCode: UInt32(kVK_Space),
            modifiers: UInt32(controlKey | optionKey)
        )

        public var description: String {
            var parts: [String] = []
            if modifiers & UInt32(controlKey) != 0 { parts.append("⌃") }
            if modifiers & UInt32(optionKey) != 0 { parts.append("⌥") }
            if modifiers & UInt32(shiftKey) != 0 { parts.append("⇧") }
            if modifiers & UInt32(cmdKey) != 0 { parts.append("⌘") }
            parts.append(keyCode == UInt32(kVK_Space) ? "Space" : "key \(keyCode)")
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
    private let signature: OSType = 0x5354_5950  // 'STYP'

    private var onPress: (@MainActor () -> Void)?
    private var onRelease: (@MainActor () -> Void)?

    public private(set) var shortcut: Shortcut?
    public private(set) var isHeld = false

    public init() {}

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
        let identifier = EventHotKeyID(signature: signature, id: 1)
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
    }

    private func handlePress() {
        // Key repeat would otherwise start a second recording while the first is running.
        guard !isHeld else { return }
        isHeld = true
        onPress?()
    }

    private func handleRelease() {
        guard isHeld else { return }
        isHeld = false
        onRelease?()
    }
}
