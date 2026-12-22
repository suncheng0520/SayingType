import AppKit
import ApplicationServices
import CoreGraphics
import os

/// Watches the mouse for a left button held still, which begins a hands-free recording,
/// and for two clicks of the middle button, which end one.
///
/// What a sequence of events means is decided by `MouseHoldPolicy`, which is tested
/// without a mouse. This type only feeds it, from two taps.
///
/// The first only listens, all the time the setting is on. It cannot alter or hold up
/// anything, and it is asked for presses and releases of every button, the left button's
/// drags, the scroll wheel and the keys, each for one fact: which button went down or came
/// up, whether a key or a wheel was touched during a press, and where the pointer is while
/// the left button is down, which is compared with where it went down and with the app's
/// own windows, and forgotten. The key code of a key is never read. Nothing is kept once
/// the press is over, and the log says what happened and never where.
///
/// The second withholds the middle button for the length of a hands-free recording; see
/// `MiddleButtonGate`. If the system will not make it, the clicks are taken from the first
/// tap instead and also reach the application under the pointer.
///
/// Both need Accessibility, which the app already needs to insert text.
@MainActor
public final class MouseHoldMonitor {

    public enum MonitorError: Error, CustomStringConvertible {
        case notPermitted
        case tapCreationFailed

        public var description: String {
            switch self {
            case .notPermitted:
                "watching the mouse needs Accessibility, which has not been granted"
            case .tapCreationFailed:
                "the system refused to create the event tap that watches the mouse"
            }
        }
    }

    private nonisolated static let log = Logger(
        subsystem: "dev.sayingtype.SayingType", category: "mouse")
    private static let tickInterval: TimeInterval = 0.05
    /// How often the main thread says it is alive to the gate: well inside its limit.
    private static let beatInterval: TimeInterval = 0.25

    private nonisolated(unsafe) var tap: CFMachPort?
    private nonisolated(unsafe) var source: CFRunLoopSource?
    private var ticker: Timer?
    private var policy = MouseHoldPolicy()
    private var gate: MiddleButtonGate?
    private var heartbeat: Timer?
    /// When the left button last came up, to know a second click from a first.
    private var lastRelease: TimeInterval = -.infinity

    /// How long the left button is held still to begin. A change applies from the next
    /// press.
    public var threshold: TimeInterval {
        get { policy.threshold }
        set { policy.threshold = newValue }
    }

    /// Whether a press at this point, in AppKit's coordinates, may begin anything. False on
    /// the app's own windows, and while something is being recorded already.
    public var mayBegin: (@MainActor (CGPoint) -> Bool)?

    private var onRing: (@MainActor (CGPoint, TimeInterval, TimeInterval) -> Void)?
    private var onPrepare: (@MainActor () -> Void)?
    private var onArm: (@MainActor () -> Void)?
    private var onStart: (@MainActor () -> Bool)?
    private var onAbandon: (@MainActor () -> Void)?
    private var onEnd: (@MainActor () -> Void)?

    public init() {}

    deinit {
        if let source { CFRunLoopRemoveSource(CFRunLoopGetMain(), source, .commonModes) }
        if let tap { CFMachPortInvalidate(tap) }
    }

    public var isRunning: Bool { tap != nil }

    /// Starts watching.
    ///
    /// - Parameters:
    ///   - onRing: the press has been still long enough to show the ring: where it went
    ///     down, how long ago, and how long it has to be held in all.
    ///   - onPrepare: the threshold is near. Followed by `onStart` or `onAbandon`.
    ///   - onArm: the threshold has passed; letting go begins a recording.
    ///   - onStart: let go after the threshold. Returns false if recording could not begin.
    ///   - onAbandon: the press came to nothing after the ring was shown.
    ///   - onEnd: the middle button was clicked twice during a recording begun this way.
    public func start(
        onRing: @escaping @MainActor (CGPoint, TimeInterval, TimeInterval) -> Void,
        onPrepare: @escaping @MainActor () -> Void,
        onArm: @escaping @MainActor () -> Void,
        onStart: @escaping @MainActor () -> Bool,
        onAbandon: @escaping @MainActor () -> Void,
        onEnd: @escaping @MainActor () -> Void
    ) throws {
        stop()
        guard AXIsProcessTrusted() else { throw MonitorError.notPermitted }

        let kinds: [CGEventType] = [
            .leftMouseDown, .leftMouseUp, .leftMouseDragged, .rightMouseDown, .otherMouseDown,
            .scrollWheel, .keyDown, .flagsChanged,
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
                    let monitor = Unmanaged<MouseHoldMonitor>.fromOpaque(userInfo)
                        .takeUnretainedValue()
                    let fact = Fact(type: type, event: event)
                    // On the main run loop, so on the main thread.
                    MainActor.assumeIsolated { monitor.handle(fact) }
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
        self.onRing = onRing
        self.onPrepare = onPrepare
        self.onArm = onArm
        self.onStart = onStart
        self.onAbandon = onAbandon
        self.onEnd = onEnd
    }

    public func stop() {
        ticker?.invalidate()
        ticker = nil
        closeGate()
        if let source {
            CFRunLoopRemoveSource(CFRunLoopGetMain(), source, .commonModes)
            self.source = nil
        }
        if let tap {
            CFMachPortInvalidate(tap)
            self.tap = nil
        }
        policy.reset()
        onRing = nil
        onPrepare = nil
        onArm = nil
        onStart = nil
        onAbandon = nil
        onEnd = nil
    }

    /// The recording begun by the mouse has ended some other way, or could not begin.
    /// Lets the middle button go back to the applications.
    public func reset() {
        policy.reset()
        closeGate()
        syncTicker()
    }

    /// Keeps the middle button from the applications until `reset`, or for this long at
    /// most. Called once a hands-free recording has begun.
    public func withholdMiddleButton(for longest: TimeInterval) {
        guard isRunning, policy.isRecording, gate == nil else { return }
        gate = MiddleButtonGate.open(
            lasting: longest,
            onPress: { [weak self] time in
                DispatchQueue.main.async {
                    MainActor.assumeIsolated { self?.middlePressed(at: time) }
                }
            },
            onFailOpen: { reason in
                Self.log.error(
                    "the middle button is let through again: \(reason, privacy: .public)")
            },
            onGone: { presses in
                Self.log.notice(
                    "the middle button is given back; it went down \(presses) times meanwhile")
            })
        guard let gate else {
            Self.log.error(
                "the middle button could not be withheld; its clicks reach the application")
            return
        }
        Self.log.notice("the middle button is withheld")
        let timer = Timer(timeInterval: Self.beatInterval, repeats: true) { _ in
            gate.beat()
        }
        // Common modes, so a menu being tracked is not taken for a stall.
        RunLoop.main.add(timer, forMode: .common)
        heartbeat = timer
    }

    private func closeGate() {
        heartbeat?.invalidate()
        heartbeat = nil
        gate?.close()
        gate = nil
    }

    // MARK: - Events

    /// What one event says, read on the tap's callback and nothing more.
    private struct Fact {
        let type: CGEventType
        let point: CGPoint
        /// Which button, for the middle one.
        let button: Int64
        /// The system's count of clicks, 2 for the second of a double click.
        let clickState: Int64
        /// Whether a modifier key is held.
        let hasModifier: Bool

        init(type: CGEventType, event: CGEvent) {
            self.type = type
            point = event.unflippedLocation
            button = event.getIntegerValueField(.mouseEventButtonNumber)
            clickState = event.getIntegerValueField(.mouseEventClickState)
            let held: CGEventFlags = [
                .maskShift, .maskControl, .maskAlternate, .maskCommand, .maskSecondaryFn,
            ]
            hasModifier = !event.flags.intersection(held).isEmpty
        }
    }

    private func handle(_ fact: Fact) {
        let now = ProcessInfo.processInfo.systemUptime
        switch fact.type {
        case .tapDisabledByTimeout, .tapDisabledByUserInput:
            // The press under way may have lost events; the poll in `tick` catches a lost
            // release, and a lost movement only means the press counts as still.
            if let tap { CGEvent.tapEnable(tap: tap, enable: true) }
        case .leftMouseDown:
            let following = MouseHoldPolicy.isFollowingClick(
                clickState: fact.clickState, sinceRelease: now - lastRelease,
                doubleClick: NSEvent.doubleClickInterval)
            let eligible = !following && !fact.hasModifier && (mayBegin?(fact.point) ?? false)
            apply(policy.buttonDown(at: now, point: fact.point, eligible: eligible))
        case .leftMouseUp:
            lastRelease = now
            apply(policy.buttonUp(at: now))
        case .leftMouseDragged:
            apply(policy.pointerMoved(to: fact.point))
        case .otherMouseDown where fact.button == MiddleButtonGate.middle:
            // While the gate is there it says when the button is pressed, withheld or not,
            // and a press seen here as well would count twice.
            guard gate == nil else { return }
            middlePressed(at: now)
        case .rightMouseDown, .otherMouseDown, .scrollWheel, .keyDown, .flagsChanged:
            apply(policy.otherInput())
        default:
            break
        }
    }

    private func middlePressed(at time: TimeInterval) {
        apply(policy.middleDown(at: time, doubleClick: NSEvent.doubleClickInterval))
    }

    private func tick() {
        let isDown = CGEventSource.buttonState(.combinedSessionState, button: .left)
        apply(
            policy.tick(
                at: ProcessInfo.processInfo.systemUptime, buttonIsDown: isDown,
                pointer: NSEvent.mouseLocation))
    }

    private func apply(_ decision: MouseHoldPolicy.Decision) {
        syncTicker()
        // Callbacks last: they may call `reset`.
        switch decision {
        case .ring:
            let held = ProcessInfo.processInfo.systemUptime - policy.pressedAt
            onRing?(policy.pressPoint, held, policy.pressThreshold)
        case .prepare:
            onPrepare?()
        case .arm:
            Self.log.notice("the mouse was held still long enough")
            onArm?()
        case .start:
            if onStart?() != true { reset() }
        case .abandon:
            onAbandon?()
        case .end:
            Self.log.notice("the middle button was clicked twice to end the recording")
            closeGate()
            onEnd?()
        case .ignore:
            break
        }
    }

    /// Runs the ticker only while a press is live, so an idle app has no timer at all.
    private func syncTicker() {
        if policy.needsTicks {
            guard ticker == nil else { return }
            let timer = Timer(timeInterval: Self.tickInterval, repeats: true) { [weak self] _ in
                MainActor.assumeIsolated { self?.tick() }
            }
            RunLoop.main.add(timer, forMode: .common)
            ticker = timer
        } else {
            ticker?.invalidate()
            ticker = nil
        }
    }
}
