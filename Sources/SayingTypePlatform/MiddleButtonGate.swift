import CoreGraphics
import Foundation
import os

/// Keeps the middle button from the application under the pointer, for as long as a
/// hands-free recording runs.
///
/// Two clicks of the middle button end such a recording, and they are meant for this app
/// alone. Reaching the application, they would do what a middle click does there: paste
/// the selection in a terminal, close a browser's tab, open a link. So their events are
/// withheld: the presses, the releases and what is dragged with the button down. No other
/// button and no key is touched, and nothing withheld is ever sent on later.
///
/// Withholding needs a tap that can drop events, where every other tap here only listens.
/// An active tap holds up what passes through it until its callback returns, so this one
/// is made to fail open:
///
/// - It exists only while a hands-free recording does, and is asked for middle-button
///   events and nothing else.
/// - It runs on a thread of its own, so a main thread that is busy, or stuck, does not
///   hold up the mouse; its callback takes a lock, compares two numbers and returns.
/// - The app's main thread has to say it is alive (`beat`) every so often. Once it has not
///   for `stallLimit`, every event is let through until the gate is gone.
/// - It lets everything through after its deadline, and takes itself down, whatever
///   anybody has said, so a recording that was never seen to end cannot leave it there.
/// - If the system switches it off for being slow, events pass, which is the system
///   failing it open; it is switched on again at its next event.
///
/// A release that comes after the recording has ended, the second click's, is withheld
/// too, so that no application sees half a click: the gate goes once the button is up.
public final class MiddleButtonGate: @unchecked Sendable {

    /// How long the app may go without saying it is alive before the button is let through.
    public static let stallLimit: TimeInterval = 2
    /// How long a gate stays to withhold a release, once it is closed with the button down.
    static let releaseWait: TimeInterval = 2
    /// The middle button, as events number it.
    static let middle: Int64 = 2

    /// What the gate knows and decides, with no tap and no thread, so it can be tested.
    struct Ledger: Equatable {

        enum Event: Equatable {
            case down, up, dragged
        }

        struct Verdict: Equatable {
            /// Whether the event is kept from the application.
            var withhold: Bool
            /// Whether the gate should go now.
            var goes: Bool
            /// Why the gate began letting the button through, if it did at this event.
            var failure: String?
        }

        var lastBeat: TimeInterval
        var deadline: TimeInterval
        var isButtonDown = false
        var closedAt: TimeInterval?
        private(set) var hasFailedOpen = false
        /// How many times the middle button went down while the gate was there, withheld
        /// or not: the one way to tell from the log whether it saw the clicks at all.
        private(set) var presses = 0

        init(openedAt now: TimeInterval, lasting longest: TimeInterval) {
            lastBeat = now
            deadline = now + longest
        }

        mutating func pass(_ event: Event, at now: TimeInterval) -> Verdict {
            var failure: String?
            if !hasFailedOpen {
                if now - lastBeat > MiddleButtonGate.stallLimit {
                    failure = "the app had not answered for \(Int(now - lastBeat)) s"
                } else if now > deadline {
                    failure = "the recording had outlasted the longest one may be"
                }
                hasFailedOpen = failure != nil
            }
            switch event {
            case .down:
                isButtonDown = true
                presses += 1
            case .up: isButtonDown = false
            case .dragged: break
            }
            return Verdict(
                withhold: !hasFailedOpen, goes: closedAt != nil && !isButtonDown,
                failure: failure)
        }

        /// Whether the gate should go, with no event to say so.
        func shouldGo(at now: TimeInterval) -> Bool {
            if now > deadline { return true }
            guard let closedAt else { return false }
            return !isButtonDown || now - closedAt > MiddleButtonGate.releaseWait
        }
    }

    private struct Shared {
        var ledger: Ledger
        var runLoop: CFRunLoop?
    }

    private let shared: OSAllocatedUnfairLock<Shared>
    private let onPress: @Sendable (TimeInterval) -> Void
    private let onFailOpen: @Sendable (String) -> Void
    private let onGone: @Sendable (Int) -> Void
    /// Touched only on the gate's own thread.
    private var tap: CFMachPort?

    private init(
        lasting longest: TimeInterval,
        onPress: @escaping @Sendable (TimeInterval) -> Void,
        onFailOpen: @escaping @Sendable (String) -> Void,
        onGone: @escaping @Sendable (Int) -> Void
    ) {
        let ledger = Ledger(openedAt: ProcessInfo.processInfo.systemUptime, lasting: longest)
        shared = OSAllocatedUnfairLock(uncheckedState: Shared(ledger: ledger))
        self.onPress = onPress
        self.onFailOpen = onFailOpen
        self.onGone = onGone
    }

    /// Puts a gate in place, or returns nil if the system would not make the tap.
    ///
    /// - Parameters:
    ///   - longest: after this many seconds everything passes and the gate goes.
    ///   - onPress: called on the gate's thread with the time of every press of the
    ///     middle button, withheld or not.
    ///   - onFailOpen: called on the gate's thread, once, with why it began to let the
    ///     button through.
    ///   - onGone: called on the gate's thread once it has gone, with how many times the
    ///     middle button went down while it was there.
    public static func open(
        lasting longest: TimeInterval,
        onPress: @escaping @Sendable (TimeInterval) -> Void,
        onFailOpen: @escaping @Sendable (String) -> Void,
        onGone: @escaping @Sendable (Int) -> Void
    ) -> MiddleButtonGate? {
        let gate = MiddleButtonGate(
            lasting: longest, onPress: onPress, onFailOpen: onFailOpen, onGone: onGone)
        let ready = DispatchSemaphore(value: 0)
        // The thread holds the gate until its run loop has stopped.
        let thread = Thread { gate.run(signalling: ready) }
        thread.name = "dev.sayingtype.middle-button"
        thread.qualityOfService = .userInteractive
        thread.start()
        // Making a tap takes a few milliseconds. Not waiting would leave a moment in which
        // a click reached the application.
        _ = ready.wait(timeout: .now() + 1)
        let isOpen = gate.shared.withLockUnchecked { $0.runLoop != nil }
        if !isOpen { gate.close() }
        return isOpen ? gate : nil
    }

    /// Says that the app is alive. Called from its main thread.
    public func beat() {
        let now = ProcessInfo.processInfo.systemUptime
        shared.withLockUnchecked { $0.ledger.lastBeat = now }
    }

    /// The recording has ended. The gate goes once the middle button is up.
    public func close() {
        let now = ProcessInfo.processInfo.systemUptime
        let runLoop = shared.withLockUnchecked { state -> CFRunLoop? in
            if state.ledger.closedAt == nil { state.ledger.closedAt = now }
            return state.ledger.shouldGo(at: now) ? state.runLoop : nil
        }
        if let runLoop { CFRunLoopStop(runLoop) }
    }

    // MARK: - On the gate's thread

    private func run(signalling ready: DispatchSemaphore) {
        let kinds: [CGEventType] = [.otherMouseDown, .otherMouseUp, .otherMouseDragged]
        let mask = kinds.reduce(CGEventMask(0)) { $0 | (CGEventMask(1) << $1.rawValue) }
        guard
            let created = CGEvent.tapCreate(
                tap: .cgSessionEventTap,
                place: .headInsertEventTap,
                options: .defaultTap,
                eventsOfInterest: mask,
                callback: { _, type, event, userInfo in
                    guard let userInfo else { return Unmanaged.passUnretained(event) }
                    let gate = Unmanaged<MiddleButtonGate>.fromOpaque(userInfo)
                        .takeUnretainedValue()
                    return gate.handle(type: type, event: event)
                },
                userInfo: Unmanaged.passUnretained(self).toOpaque()
            )
        else {
            ready.signal()
            return
        }
        let runLoop = CFRunLoopGetCurrent()
        let source = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, created, 0)
        CFRunLoopAddSource(runLoop, source, .commonModes)
        CGEvent.tapEnable(tap: created, enable: true)
        tap = created
        // Looks at the deadline, and at a close that waits for a release, four times a
        // second, so that the gate goes even if no event ever comes.
        let watch = CFRunLoopTimerCreateWithHandler(
            kCFAllocatorDefault, CFAbsoluteTimeGetCurrent() + 0.25, 0.25, 0, 0
        ) { [self] _ in
            let now = ProcessInfo.processInfo.systemUptime
            if shared.withLockUnchecked({ $0.ledger.shouldGo(at: now) }) {
                CFRunLoopStop(CFRunLoopGetCurrent())
            }
        }
        CFRunLoopAddTimer(runLoop, watch, .commonModes)
        shared.withLockUnchecked { $0.runLoop = runLoop }
        ready.signal()

        CFRunLoopRun()

        let presses = shared.withLockUnchecked { state -> Int in
            state.runLoop = nil
            return state.ledger.presses
        }
        CFRunLoopTimerInvalidate(watch)
        CGEvent.tapEnable(tap: created, enable: false)
        CFRunLoopRemoveSource(runLoop, source, .commonModes)
        CFMachPortInvalidate(created)
        tap = nil
        onGone(presses)
    }

    private func handle(type: CGEventType, event: CGEvent) -> Unmanaged<CGEvent>? {
        let pass = Unmanaged.passUnretained(event)
        let kind: Ledger.Event
        switch type {
        case .tapDisabledByTimeout, .tapDisabledByUserInput:
            if let tap { CGEvent.tapEnable(tap: tap, enable: true) }
            return pass
        case .otherMouseDown: kind = .down
        case .otherMouseUp: kind = .up
        case .otherMouseDragged: kind = .dragged
        default: return pass
        }
        guard event.getIntegerValueField(.mouseEventButtonNumber) == Self.middle else {
            return pass
        }
        let now = ProcessInfo.processInfo.systemUptime
        let verdict = shared.withLockUnchecked { $0.ledger.pass(kind, at: now) }
        if let failure = verdict.failure { onFailOpen(failure) }
        if kind == .down { onPress(now) }
        if verdict.goes { CFRunLoopStop(CFRunLoopGetCurrent()) }
        return verdict.withhold ? nil : pass
    }
}
