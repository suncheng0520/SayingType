import AppKit
import SwiftUI

/// A small window that floats over whatever is being typed into and never takes its place.
///
/// The one requirement that shapes it: it must never take focus. The whole point of the
/// app is to put text where the person was already typing, and a window that activates
/// moves the insertion point to itself, so a panel that steals focus does not merely look
/// wrong, it breaks the feature.
///
/// Three things together make that true. `.nonactivatingPanel` stops the panel activating
/// the application. `canBecomeKey` returning false stops it taking keyboard focus if
/// something tries to give it. And a panel with nothing to click and nothing to move
/// ignores the mouse altogether, so a click passes through to what is underneath.
///
/// A panel that can be moved takes the mouse, and is moved from here and not by the
/// window server. What it shows changes while it is being dragged, a second counted or a
/// sentence ended, and each change works out the frame again: the place has to be known
/// here at every moment, or the panel would jump back to where the drag began.
///
/// What is drawn inside is SwiftUI. The window, its blurred background and its rounded
/// corners are AppKit, because those are the parts SwiftUI cannot state.
///
/// The corners are a mask on the background and not a corner radius on its layer. Rounding
/// the layer rounds what is drawn and leaves the window itself a rectangle as far as the
/// system knows, and once the panel had changed size the system drew its shadow for that
/// rectangle: none inside it, so each corner showed a square of whatever was behind,
/// unshadowed, which on a light page is a white notch at all four.
///
/// AppKit promises the right shadow for a mask on the view that is the window's content.
/// This one is on a view inside that, so that the background can fade without the words,
/// and the shadow has followed it all the same, on macOS 27.3. What holds it is the
/// on-screen test of the corners, which photographs them, and nothing else does.
///
/// A panel may be made with no shadow at all (`hasShadow`). The system draws a shadow
/// darkest where it meets the window, and round a background that shows through that is
/// a dark line all the way round: the indicator's "black edge". Without one the mask is
/// still what gives the panel its shape, and nothing is drawn outside it.
@MainActor
final class FloatingPanel<Content: View> {

    private final class Panel: NSPanel {
        override var canBecomeKey: Bool { false }
        override var canBecomeMain: Bool { false }
    }

    private enum Drag {
        case began, moved, ended
    }

    /// What the window holds: the background, and what is drawn in front of it. It says
    /// when the pointer comes and goes, and when it drags.
    ///
    /// The two are beside each other and not one inside the other, so that the background
    /// can be let fade without what is written on it. Fading the whole panel was tried,
    /// and the words went with it: over a page of text neither could be read.
    private final class Surface: NSView {
        var onHover: ((Bool) -> Void)?
        /// Set on a panel that can be moved, which then is one thing to take hold of:
        /// nothing inside it is told of the mouse.
        var onDrag: ((Drag) -> Void)?
        private var tracking: NSTrackingArea?

        override func hitTest(_ point: NSPoint) -> NSView? {
            let hit = super.hitTest(point)
            return onDrag == nil || hit == nil ? hit : self
        }

        /// The panel is never the key window, so the click that takes hold of it is
        /// always a first one.
        override func acceptsFirstMouse(for event: NSEvent?) -> Bool { onDrag != nil }

        override func mouseDown(with event: NSEvent) {
            guard let onDrag else { return super.mouseDown(with: event) }
            onDrag(.began)
        }

        override func mouseDragged(with event: NSEvent) {
            guard let onDrag else { return super.mouseDragged(with: event) }
            onDrag(.moved)
        }

        override func mouseUp(with event: NSEvent) {
            guard let onDrag else { return super.mouseUp(with: event) }
            onDrag(.ended)
        }

        override func updateTrackingAreas() {
            super.updateTrackingAreas()
            if let tracking { removeTrackingArea(tracking) }
            // `.activeAlways`, because this panel is never the key window.
            let area = NSTrackingArea(
                rect: bounds, options: [.mouseEnteredAndExited, .activeAlways], owner: self)
            addTrackingArea(area)
            tracking = area
        }

        override func mouseEntered(with event: NSEvent) { onHover?(true) }
        override func mouseExited(with event: NSEvent) { onHover?(false) }
    }

    private final class Hosting: NSHostingView<Content> {
        /// The panel is never the key window, so every click on it is a first click, and
        /// a button that waited for a second one would never be pressed.
        override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    }

    /// Says how large a piece of content wants to be, without putting it anywhere.
    @MainActor
    private final class Sizer {
        private var controller: NSHostingController<Content>?

        func sizeThatFits(_ content: Content) -> NSSize {
            let controller = self.controller ?? NSHostingController(rootView: content)
            self.controller = controller
            controller.rootView = content
            let size = controller.sizeThatFits(in: NSSize(width: 4000, height: 4000))
            return NSSize(width: size.width.rounded(.up), height: size.height.rounded(.up))
        }
    }

    private let takesClicks: Bool
    private let isMovable: Bool
    private let aboveBottom: CGFloat
    private let hasShadow: Bool
    private var panel: Panel?
    private var background: NSVisualEffectView?
    private var hosting: Hosting?
    private var cornerRadius: CGFloat = 0
    private let sizer = Sizer()
    /// The screen it appeared on, kept until it is hidden, so that it does not follow the
    /// pointer to another screen halfway through a sentence.
    private var screen: NSScreen?

    /// Counts every showing and every going, so that a panel on its way out can tell
    /// whether it has been asked for again in the meantime.
    private var turn = 0
    /// Whether it is fading out at this moment.
    private(set) var isLeaving = false

    /// Where a person has put it, or nil for where it stands of its own accord.
    var place: PanelPlace? {
        didSet {
            guard place != oldValue, grip == nil, !isLeaving, let panel, panel.isVisible,
                let visible = screen?.visibleFrame
            else { return }
            panel.setFrame(frame(of: panel.frame.size, in: visible), display: true)
        }
    }

    /// How much of what is behind it shows through the background, from 0 for none to 1.
    /// What is written on it stays as it is. With Reduce Transparency on nothing shows
    /// through, whatever this says.
    var transparency: CGFloat = 0 {
        didSet { background?.alphaValue = backgroundOpacity }
    }

    var backgroundOpacity: CGFloat {
        NSWorkspace.shared.accessibilityDisplayShouldReduceTransparency ? 1 : 1 - transparency
    }

    /// Where the pointer took hold, and how far that is from the middle of the panel's
    /// bottom edge, while a button is down on it.
    private var grip: (start: NSPoint, offset: NSSize, hasMoved: Bool)?

    /// Whether a person has hold of it at this moment.
    var isHeld: Bool { grip != nil }

    /// Called when a panel has been put somewhere and let go of.
    var onMoved: ((PanelPlace) -> Void)?

    /// Called when a panel that can be moved was pressed and let go of where it was: a
    /// click, and not a drag.
    var onClick: (() -> Void)?

    /// Called when the pointer enters or leaves a panel that takes clicks.
    var onHover: ((Bool) -> Void)?

    var isVisible: Bool { panel?.isVisible ?? false }

    /// Where it is, on which screen, and which window it is. For the test that puts the
    /// real thing on the real screen and looks at where it went.
    var frame: NSRect? { panel?.frame }
    var visibleFrameOfItsScreen: NSRect? { screen?.visibleFrame }
    var windowNumber: Int? { panel?.windowNumber }
    var opacity: CGFloat? { panel?.alphaValue }

    /// - Parameters:
    ///   - takesClicks: false for a panel that only shows something, which then lets
    ///     every click through.
    ///   - isMovable: whether it can be dragged. It then takes the clicks that land on
    ///     it, and nothing inside it can be clicked.
    ///   - aboveBottom: how far above the bottom of the screen it sits until it is moved.
    ///   - hasShadow: whether the system draws a shadow round it, and with it a dark line
    ///     at its edge.
    init(
        takesClicks: Bool, isMovable: Bool = false, aboveBottom: CGFloat = 120,
        hasShadow: Bool = true
    ) {
        self.takesClicks = takesClicks
        self.isMovable = isMovable
        self.aboveBottom = aboveBottom
        self.hasShadow = hasShadow
    }

    /// Puts the content on screen, with the panel sized to it.
    func show(_ content: Content, cornerRadius: CGFloat) {
        if panel == nil { build(content) }
        guard let panel, let hosting, let background else { return }
        hosting.rootView = content
        // Asked of SwiftUI directly. The hosting view's own `fittingSize` is worked out
        // from the constraints it installs, and it has been told to install none, so it
        // answers zero: a panel that is on screen, in the right place, and invisible.
        let size = size(of: content)
        if !panel.isVisible || screen == nil {
            screen =
                NSScreen.screens.first { $0.frame.contains(NSEvent.mouseLocation) }
                ?? NSScreen.main
        }
        turn += 1
        if let visible = screen?.visibleFrame {
            let frame = frame(of: size, in: visible)
            if isLeaving {
                // A press made while the last notice is still on its way out. An
                // animation in flight goes on writing the frame and the opacity until
                // another takes its place, so one that takes no time takes its place.
                NSAnimationContext.runAnimationGroup { context in
                    context.duration = 0
                    panel.animator().alphaValue = 1
                    panel.animator().setFrame(frame, display: true)
                }
            }
            panel.setFrame(frame, display: true)
        } else {
            panel.setContentSize(size)
        }
        isLeaving = false
        panel.alphaValue = 1
        background.alphaValue = backgroundOpacity
        if cornerRadius != self.cornerRadius {
            background.maskImage = Self.mask(cornerRadius: cornerRadius)
            self.cornerRadius = cornerRadius
        }
        panel.invalidateShadow()
        panel.orderFrontRegardless()
    }

    /// Where a panel of this size stands: where it was put, or else bottom centre, out of
    /// the way of what is being written.
    private func frame(of size: NSSize, in visible: NSRect) -> NSRect {
        if let place { return place.frame(of: size, in: visible) }
        return NSRect(
            x: (visible.midX - size.width / 2).rounded(),
            y: visible.minY + aboveBottom,
            width: size.width,
            height: size.height
        )
    }

    // MARK: - Being moved

    /// How far the pointer goes before a press is a drag. A click that slips a point has
    /// not put the panel anywhere.
    static var slack: CGFloat { 3 }

    private func dragged(_ drag: Drag) {
        // Asked of the screen and not of the event, whose point is measured from a window
        // that is itself on the move.
        let pointer = NSEvent.mouseLocation
        switch drag {
        case .began: takeHold(at: pointer)
        case .moved: move(to: pointer)
        case .ended: letGo()
        }
    }

    /// A button went down on the panel at this point of the screen.
    func takeHold(at pointer: NSPoint) {
        guard isMovable, let panel, panel.isVisible, !isLeaving else { return }
        grip = (
            pointer,
            NSSize(width: pointer.x - panel.frame.midX, height: pointer.y - panel.frame.minY),
            false
        )
    }

    /// The pointer went here with the button still down.
    ///
    /// The panel stays whole on the screen the pointer is on, and the place is taken from
    /// where it can be seen to be, not from where the pointer would have it.
    func move(to pointer: NSPoint) {
        guard let grip, let panel else { return }
        let gone = hypot(pointer.x - grip.start.x, pointer.y - grip.start.y)
        guard grip.hasMoved || gone >= Self.slack else { return }
        self.grip?.hasMoved = true
        screen = NSScreen.screens.first { $0.frame.contains(pointer) } ?? screen
        guard let visible = screen?.visibleFrame else { return }
        let size = panel.frame.size
        let wanted = NSRect(
            x: pointer.x - grip.offset.width - size.width / 2,
            y: pointer.y - grip.offset.height,
            width: size.width, height: size.height)
        let frame = PanelPlace.keep(wanted, in: visible)
        place = PanelPlace(of: frame, in: visible)
        panel.setFrame(frame, display: true)
    }

    /// The button came up. Where the pointer went no further than a slip, it was a click.
    func letGo() {
        guard let grip else { return }
        loseHold()
        if !grip.hasMoved { onClick?() }
    }

    /// The panel went away from under the button, or the button came up. Where it was
    /// dragged to is kept; nothing is clicked.
    private func loseHold() {
        guard let grip else { return }
        self.grip = nil
        if grip.hasMoved, let place { onMoved?(place) }
    }

    /// The shape of the panel: opaque where the panel is, clear outside its corners.
    ///
    /// As small as it can be, with the middle marked as the part to stretch, so one image
    /// serves a panel of any size.
    static func mask(cornerRadius radius: CGFloat) -> NSImage {
        // A continuous corner leaves the straight edge sooner than its radius says.
        let corner = (radius * 1.6).rounded(.up)
        let side = corner * 2 + 1
        let image = NSImage(size: NSSize(width: side, height: side), flipped: false) { rect in
            guard let context = NSGraphicsContext.current?.cgContext else { return false }
            context.addPath(
                Path(roundedRect: rect, cornerRadius: radius, style: .continuous).cgPath)
            context.setFillColor(NSColor.black.cgColor)
            context.fillPath()
            return true
        }
        image.capInsets = NSEdgeInsets(top: corner, left: corner, bottom: corner, right: corner)
        image.resizingMode = .stretch
        return image
    }

    /// How large the panel will be for this content.
    func size(of content: Content) -> NSSize {
        sizer.sizeThatFits(content)
    }

    /// Replaces what is drawn and leaves the panel where and as large as it is. For what
    /// changes many times a second.
    func redraw(_ content: Content) {
        hosting?.rootView = content
    }

    func hide() {
        // A panel that is gone may never hear the button come up.
        loseHold()
        turn += 1
        isLeaving = false
        panel?.orderOut(nil)
        panel?.alphaValue = 1
        screen = nil
    }

    /// How far a panel rises as it goes, and how long going takes.
    static var rise: CGFloat { 14 }
    static var leaving: Double { 0.22 }

    /// Takes the panel away by letting it rise a little as it fades, which is how to say
    /// "done" without a word more: it went up, the way the sentence went into the page.
    ///
    /// Showing it again before it has gone brings it back whole, where it belongs. It is
    /// taken off the screen by the clock and not by the animation's own ending, so that
    /// it goes whether or not anything is drawing the animation. With Reduce Motion on
    /// it fades where it is.
    func leave() {
        guard let panel, panel.isVisible, !isLeaving else { return }
        loseHold()
        turn += 1
        let mine = turn
        isLeaving = true
        var higher = panel.frame
        if !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
            higher.origin.y += Self.rise
        }
        NSAnimationContext.runAnimationGroup { context in
            context.duration = Self.leaving
            context.timingFunction = CAMediaTimingFunction(name: .easeIn)
            panel.animator().alphaValue = 0
            panel.animator().setFrame(higher, display: true)
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + Self.leaving + 0.03) { [weak self] in
            guard let self, self.turn == mine else { return }
            self.hide()
        }
    }

    private func build(_ content: Content) {
        let panel = Panel(
            contentRect: NSRect(x: 0, y: 0, width: 280, height: 44),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        // Above ordinary windows but below the menu bar, so it never covers system UI.
        panel.level = .floating
        panel.isFloatingPanel = true
        panel.hidesOnDeactivate = false
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = hasShadow
        panel.ignoresMouseEvents = !(takesClicks || isMovable)
        if !takesClicks {
            // The system fades and shrinks a panel it is told to take away, and for the
            // 0.28 s that lasts it goes on doing so to one that has been shown again: on
            // screen, with the opacity it was given, and not to be seen. What only shows
            // something is shown again as soon as there is something else to show.
            panel.animationBehavior = .none
        }
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary]

        let surface = Surface(frame: panel.contentView?.bounds ?? .zero)
        surface.onHover = { [weak self] inside in self?.onHover?(inside) }
        if isMovable {
            surface.onDrag = { [weak self] drag in self?.dragged(drag) }
        }
        let background = NSVisualEffectView(frame: surface.bounds)
        background.autoresizingMask = [.width, .height]
        background.material = .hudWindow
        background.state = .active
        background.blendingMode = .behindWindow

        let hosting = Hosting(rootView: content)
        // Sized by `show`, from what the content asks for. Left to itself the hosting
        // view also tries to size the window, and the two disagree.
        hosting.sizingOptions = []
        hosting.frame = surface.bounds
        hosting.autoresizingMask = [.width, .height]
        surface.addSubview(background)
        surface.addSubview(hosting)

        panel.contentView = surface
        self.panel = panel
        self.background = background
        self.hosting = hosting
    }
}
