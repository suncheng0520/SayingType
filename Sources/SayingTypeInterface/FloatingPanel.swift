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
/// something tries to give it. And a panel that has nothing to click ignores the mouse
/// altogether, so a click passes through to what is underneath.
///
/// What is drawn inside is SwiftUI. The window, its blurred background and its rounded
/// corners are AppKit, because those are the parts SwiftUI cannot state.
///
/// The corners are a mask on the background and not a corner radius on its layer. Rounding
/// the layer rounds what is drawn and leaves the window itself a rectangle as far as the
/// system knows, and once the panel had changed size the system drew its shadow for that
/// rectangle: none inside it, so each corner showed a square of whatever was behind,
/// unshadowed, which on a light page is a white notch at all four. A mask on the view that
/// is the window's content is the one thing that changes the window's own shape.
@MainActor
final class FloatingPanel<Content: View> {

    private final class Panel: NSPanel {
        override var canBecomeKey: Bool { false }
        override var canBecomeMain: Bool { false }
    }

    /// The panel's background, which also says when the pointer comes and goes.
    private final class Background: NSVisualEffectView {
        var onHover: ((Bool) -> Void)?
        private var tracking: NSTrackingArea?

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
    private let aboveBottom: CGFloat
    private var panel: Panel?
    private var background: Background?
    private var hosting: Hosting?
    private var cornerRadius: CGFloat = 0
    private let sizer = Sizer()
    /// The screen it appeared on, kept until it is hidden, so that it does not follow the
    /// pointer to another screen halfway through a sentence.
    private var screen: NSScreen?

    /// Called when the pointer enters or leaves a panel that takes clicks.
    var onHover: ((Bool) -> Void)?

    var isVisible: Bool { panel?.isVisible ?? false }

    /// Where it is, on which screen, and which window it is. For the test that puts the
    /// real thing on the real screen and looks at where it went.
    var frame: NSRect? { panel?.frame }
    var visibleFrameOfItsScreen: NSRect? { screen?.visibleFrame }
    var windowNumber: Int? { panel?.windowNumber }

    /// - Parameters:
    ///   - takesClicks: false for a panel that only shows something, which then lets
    ///     every click through.
    ///   - aboveBottom: how far above the bottom of the screen it sits.
    init(takesClicks: Bool, aboveBottom: CGFloat = 120) {
        self.takesClicks = takesClicks
        self.aboveBottom = aboveBottom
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
        if let visible = screen?.visibleFrame {
            // Bottom centre, out of the way of what is being written.
            panel.setFrame(
                NSRect(
                    x: (visible.midX - size.width / 2).rounded(),
                    y: visible.minY + aboveBottom,
                    width: size.width,
                    height: size.height
                ),
                display: true
            )
        } else {
            panel.setContentSize(size)
        }
        if cornerRadius != self.cornerRadius {
            background.maskImage = Self.mask(cornerRadius: cornerRadius)
            self.cornerRadius = cornerRadius
        }
        panel.invalidateShadow()
        panel.orderFrontRegardless()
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
        panel?.orderOut(nil)
        screen = nil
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
        panel.hasShadow = true
        panel.ignoresMouseEvents = !takesClicks
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary]

        let background = Background(frame: panel.contentView?.bounds ?? .zero)
        background.onHover = { [weak self] inside in self?.onHover?(inside) }
        background.material = .hudWindow
        background.state = .active
        background.blendingMode = .behindWindow

        let hosting = Hosting(rootView: content)
        // Sized by `show`, from what the content asks for. Left to itself the hosting
        // view also tries to size the window, and the two disagree.
        hosting.sizingOptions = []
        hosting.frame = background.bounds
        hosting.autoresizingMask = [.width, .height]
        background.addSubview(hosting)

        panel.contentView = background
        self.panel = panel
        self.background = background
        self.hosting = hosting
    }
}
