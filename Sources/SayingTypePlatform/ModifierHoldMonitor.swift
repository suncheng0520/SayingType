import AppKit
import ApplicationServices
import Carbon.HIToolbox
import CoreGraphics

/// Watches for right Command held on its own, and reports when that becomes a dictation.
///
/// `PushToTalkHotkey` cannot do this: Carbon registers a key with modifiers, never a
/// modifier by itself. The only way to see a bare modifier go down and come up while another
/// application is in front is an event tap, which is what this is.
///
/// The tap is listen-only. It cannot alter or swallow anything the user types, and a slow
/// callback here cannot hold up the keyboard for the rest of the system the way an active
/// tap can. It is asked for four kinds of event and uses them for one bit each: modifier
/// changes say whether right Command is down, and key-downs and mouse-downs say only that
/// something else happened during the hold. The key code of a key-down is never read. Where
/// a mouse-down fell is, and only to ask whether it was on the app's own indicator.
///
/// Two limits, both the system's. The tap needs Accessibility, which the app already needs
/// to insert text, so this asks for nothing new. And while Secure Input is on, as it is in a
/// password field, taps receive no keyboard events at all, so the hold does nothing there;
/// the Carbon shortcuts keep working and stay available as the alternative.
///
/// What a sequence of events means is decided by `ModifierHoldPolicy`, which is tested
/// without a keyboard. This type only feeds it.
@MainActor
public final class ModifierHoldMonitor {

    public enum MonitorError: Error, CustomStringConvertible {
        /// Neither Accessibility nor Input Monitoring has been granted.
        case notPermitted
        /// Permission is in place and the system still refused the tap.
        case tapCreationFailed

        public var description: String {
            switch self {
            case .notPermitted:
                "watching for right Command needs Accessibility, which has not been granted"
            case .tapCreationFailed:
                "the system refused to create the event tap that watches for right Command"
            }
        }
    }

    /// How the key is named to the user.
    public static let keyTitle = "右 ⌘"

    private static let keyCode = Int64(kVK_RightCommand)
    // Device-dependent modifier bits from IOLLEvent.h, which say which side a modifier is
    // on. The generic `.maskCommand` cannot: it is set for either Command key.
    private static let rightCommandBit: UInt64 = 0x10  // NX_DEVICERCMDKEYMASK
    private static let leftCommandBit: UInt64 = 0x08  // NX_DEVICELCMDKEYMASK

    /// How often the policy is consulted while the key is down. It bounds how late the
    /// threshold can be noticed, so 0.5 s means at most 0.55 s.
    private static let tickInterval: TimeInterval = 0.05

    // `nonisolated(unsafe)` for the same reason as in `PushToTalkHotkey`: `deinit` runs
    // outside the actor and must still be able to tear the tap down. A tap left installed
    // would go on calling back into freed memory.
    private nonisolated(unsafe) var tap: CFMachPort?
    private nonisolated(unsafe) var source: CFRunLoopSource?
    private var ticker: Timer?
    private var policy: ModifierHoldPolicy

    /// Whether a press at this point, in AppKit's coordinates, lands on the app's own
    /// indicator, which makes it a person moving that and not a shortcut.
    public var isOnIndicator: (@MainActor (CGPoint) -> Bool)?

    private var onPrepare: (@MainActor () -> Void)?
    private var onAbandon: (@MainActor () -> Void)?
    private var onStart: (@MainActor () -> Bool)?
    private var onStop: (@MainActor () -> Void)?
    private var onCancel: (@MainActor () -> Void)?

    public init(threshold: TimeInterval = ModifierHoldPolicy.defaultThreshold) {
        policy = ModifierHoldPolicy(threshold: threshold)
    }

    deinit {
        if let source { CFRunLoopRemoveSource(CFRunLoopGetMain(), source, .commonModes) }
        if let tap { CFMachPortInvalidate(tap) }
    }

    public var isRunning: Bool { tap != nil }

    /// Starts watching.
    ///
    /// - Parameters:
    ///   - onPrepare: the key went down alone and may become a hold. Nothing should be
    ///     shown for it. Followed by `onStart` or `onAbandon`.
    ///   - onAbandon: it did not become a hold: a tap, or the first key of a shortcut.
    ///   - onStart: the hold passed the threshold. Returns false if recording could not
    ///     begin, so the rest of this press is ignored.
    ///   - onStop: the key was released after a recording began.
    ///   - onCancel: another key or a click arrived during the recording, so it was a
    ///     shortcut after all and what was captured should be thrown away. Not for a click
    ///     that `isOnIndicator` says is on the indicator.
    public func start(
        onPrepare: @escaping @MainActor () -> Void = {},
        onAbandon: @escaping @MainActor () -> Void = {},
        onStart: @escaping @MainActor () -> Bool,
        onStop: @escaping @MainActor () -> Void,
        onCancel: @escaping @MainActor () -> Void
    ) throws {
        stop()

        // Checked rather than discovered. Creating a keyboard tap without permission makes
        // macOS show its own Input Monitoring prompt, on top of the Accessibility prompt
        // the app already raises, and two prompts for one feature reads as two problems.
        guard AXIsProcessTrusted() || CGPreflightListenEventAccess() else {
            throw MonitorError.notPermitted
        }

        let kinds: [CGEventType] = [
            .flagsChanged, .keyDown, .leftMouseDown, .rightMouseDown, .otherMouseDown,
        ]
        let mask = kinds.reduce(CGEventMask(0)) { $0 | (CGEventMask(1) << $1.rawValue) }

        guard
            let created = CGEvent.tapCreate(
                tap: .cgSessionEventTap,
                place: .headInsertEventTap,
                options: .listenOnly,
                eventsOfInterest: mask,
                callback: { _, type, event, userInfo in
                    guard let userInfo else { return Unmanaged.passUnretained(event) }
                    let monitor = Unmanaged<ModifierHoldMonitor>.fromOpaque(userInfo)
                        .takeUnretainedValue()
                    let keyCode = event.getIntegerValueField(.keyboardEventKeycode)
                    let flags = event.flags.rawValue
                    let location = event.unflippedLocation
                    // The source is on the main run loop, so this is the main thread; the
                    // compiler cannot know that from a C callback.
                    MainActor.assumeIsolated {
                        monitor.handle(
                            type: type, keyCode: keyCode, flags: flags, location: location)
                    }
                    return Unmanaged.passUnretained(event)
                },
                userInfo: Unmanaged.passUnretained(self).toOpaque()
            )
        else { throw MonitorError.tapCreationFailed }

        let runLoopSource = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, created, 0)
        CFRunLoopAddSource(CFRunLoopGetMain(), runLoopSource, .commonModes)
        CGEvent.tapEnable(tap: created, enable: true)

        tap = created
        source = runLoopSource
        self.onPrepare = onPrepare
        self.onAbandon = onAbandon
        self.onStart = onStart
        self.onStop = onStop
        self.onCancel = onCancel
    }

    public func stop() {
        ticker?.invalidate()
        ticker = nil
        if let source {
            CFRunLoopRemoveSource(CFRunLoopGetMain(), source, .commonModes)
            self.source = nil
        }
        if let tap {
            CFMachPortInvalidate(tap)
            self.tap = nil
        }
        policy.reset()
        onPrepare = nil
        onAbandon = nil
        onStart = nil
        onStop = nil
        onCancel = nil
    }

    /// The recording was ended by something other than this monitor: the time limit, or a
    /// failure. The key may still be down; the rest of the press is ignored.
    public func reset() {
        policy.reset()
        syncTicker()
    }

    // MARK: - Events

    private func handle(type: CGEventType, keyCode: Int64, flags: UInt64, location: CGPoint) {
        let now = ProcessInfo.processInfo.systemUptime
        switch type {
        case .tapDisabledByTimeout, .tapDisabledByUserInput:
            // The system switches a tap off when it judges it too slow, and tells it so
            // with this event. Nothing turns it back on unless we do. A release that was
            // lost while it was off is caught by the poll in `tick`.
            if let tap { CGEvent.tapEnable(tap: tap, enable: true) }
        case .flagsChanged where keyCode == Self.keyCode:
            if Self.isRightCommandDown(flags) {
                apply(policy.modifierDown(at: now, alone: Self.isAlone(flags)))
            } else {
                apply(policy.modifierUp(at: now))
            }
        case .flagsChanged, .keyDown:
            apply(policy.otherInput())
        case .leftMouseDown, .rightMouseDown, .otherMouseDown:
            apply(policy.mouseDown(onIndicator: isOnIndicator?(location) ?? false))
        default:
            break
        }
    }

    private func tick() {
        let isDown = CGEventSource.keyState(
            .combinedSessionState, key: CGKeyCode(kVK_RightCommand))
        apply(policy.tick(at: ProcessInfo.processInfo.systemUptime, modifierIsDown: isDown))
    }

    private func apply(_ decision: ModifierHoldPolicy.Decision) {
        // Callbacks last. They may call `reset`, and nothing here should read the policy
        // after that as if it were still in the state that produced the decision.
        switch decision {
        case .prepare:
            syncTicker()
            onPrepare?()
        case .abandon:
            syncTicker()
            onAbandon?()
        case .start:
            syncTicker()
            if onStart?() != true { reset() }
        case .stop:
            syncTicker()
            onStop?()
        case .cancel:
            syncTicker()
            onCancel?()
        case .ignore:
            syncTicker()
        }
    }

    /// Runs the ticker only while a press is live, so an idle app has no timer at all.
    private func syncTicker() {
        if policy.needsTicks {
            guard ticker == nil else { return }
            let timer = Timer(timeInterval: Self.tickInterval, repeats: true) { [weak self] _ in
                MainActor.assumeIsolated { self?.tick() }
            }
            // Common modes, so the threshold is still noticed while a menu is tracking.
            RunLoop.main.add(timer, forMode: .common)
            ticker = timer
        } else {
            ticker?.invalidate()
            ticker = nil
        }
    }

    // MARK: - Reading the flags

    private static func isRightCommandDown(_ flags: UInt64) -> Bool {
        if flags & rightCommandBit != 0 { return true }
        // Some keyboards and remappers report no device-dependent bits at all. Then the
        // event's own key code already says it was right Command, and the generic flag
        // says which way it went.
        let noSideInformation = flags & (rightCommandBit | leftCommandBit) == 0
        return noSideInformation && flags & CGEventFlags.maskCommand.rawValue != 0
    }

    /// Whether right Command is the only modifier held. Caps Lock is a state rather than a
    /// held key, so it does not count.
    private static func isAlone(_ flags: UInt64) -> Bool {
        let others: CGEventFlags = [.maskShift, .maskControl, .maskAlternate, .maskSecondaryFn]
        return flags & others.rawValue == 0 && flags & leftCommandBit == 0
    }
}
