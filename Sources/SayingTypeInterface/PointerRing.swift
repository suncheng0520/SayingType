import AppKit
import SwiftUI

/// The ring that fills by the pointer while the mouse button is held still, and says when
/// letting go will begin a recording.
///
/// It is the whole of what a person sees of the gesture until the recording begins, so it
/// says two things and no more: how much longer to hold, and that it is enough. It fills as
/// a clock of the whole hold, so it appears already a quarter full: what is left of the
/// ring is what is left to hold. Full, it turns red with a microphone in it, the colour of
/// the bars that listen.
///
/// It stands up and to the right of the pointer, clear of the arrow and of what was
/// pressed, and on the other side where the screen ends. It takes no clicks and no focus,
/// above menus, so that it is seen over a menu a long press has opened.
struct RingView: View {
    /// How much of the hold has passed, 0 to 1.
    let progress: Double
    let isArmed: Bool

    static let diameter: CGFloat = 30
    static let stroke: CGFloat = 4

    var body: some View {
        ZStack {
            Circle()
                .fill(Color(nsColor: .windowBackgroundColor).opacity(0.92))
                .shadow(color: .black.opacity(0.3), radius: 2, y: 1)
            Circle()
                .inset(by: Self.stroke / 2 + 2)
                .stroke(Color.secondary.opacity(0.3), lineWidth: Self.stroke)
            Circle()
                .inset(by: Self.stroke / 2 + 2)
                .trim(from: 0, to: isArmed ? 1 : min(1, max(0, progress)))
                .stroke(
                    isArmed ? Color(nsColor: .systemRed) : Color.primary.opacity(0.75),
                    style: StrokeStyle(lineWidth: Self.stroke, lineCap: .round)
                )
                .rotationEffect(.degrees(-90))
            if isArmed {
                Image(systemName: "mic.fill")
                    .font(.system(size: 10, weight: .bold))
                    .foregroundStyle(Color(nsColor: .systemRed))
            }
        }
        .frame(width: Self.diameter, height: Self.diameter)
        .padding(PointerRing.margin)
    }
}

/// The ring, filling by itself from when the press began.
struct RingClock: View {
    let began: Date
    let lasting: TimeInterval
    let isArmed: Bool

    var body: some View {
        TimelineView(.animation(paused: isArmed)) { context in
            RingView(
                progress: context.date.timeIntervalSince(began) / lasting, isArmed: isArmed)
        }
    }
}

@MainActor
package final class PointerRing {

    private final class Panel: NSPanel {
        override var canBecomeKey: Bool { false }
        override var canBecomeMain: Bool { false }
    }

    /// Room round the ring for its shadow.
    static let margin: CGFloat = 7
    static var side: CGFloat { RingView.diameter + 2 * margin }
    /// From the pointer to the middle of the ring, across and up.
    static let offset: CGFloat = 26

    private var panel: Panel?
    private var hosting: NSHostingView<RingClock>?
    private var clock = RingClock(began: .now, lasting: 1, isArmed: false)

    package init() {}

    package var isVisible: Bool { panel?.isVisible ?? false }
    var frame: NSRect? { panel?.frame }
    var windowNumber: Int? { panel?.windowNumber }

    /// Shows the ring by a press.
    ///
    /// - Parameters:
    ///   - pointer: where the press went down, in AppKit's coordinates.
    ///   - held: how long ago it went down.
    ///   - lasting: how long it has to be held in all.
    package func show(at pointer: NSPoint, heldFor held: TimeInterval, of lasting: TimeInterval) {
        if panel == nil { build() }
        guard let panel, let hosting else { return }
        clock = RingClock(
            began: Date(timeIntervalSinceNow: -held), lasting: lasting, isArmed: false)
        hosting.rootView = clock
        let screen =
            NSScreen.screens.first { $0.frame.contains(pointer) } ?? NSScreen.main
        let bounds = screen?.frame ?? NSRect(origin: .zero, size: CGSize(width: 1e4, height: 1e4))
        panel.setFrame(Self.frame(beside: pointer, within: bounds), display: true)
        panel.orderFrontRegardless()
    }

    /// The hold is long enough.
    package func arm() {
        guard isVisible else { return }
        clock = RingClock(began: clock.began, lasting: clock.lasting, isArmed: true)
        hosting?.rootView = clock
    }

    package func hide() {
        panel?.orderOut(nil)
    }

    /// Where the ring's window stands for a press at this point: up and to the right of it,
    /// or to the left and below where that would leave the screen.
    static func frame(beside pointer: NSPoint, within screen: NSRect) -> NSRect {
        var centre = NSPoint(x: pointer.x + offset, y: pointer.y + offset)
        if centre.x + side / 2 > screen.maxX { centre.x = pointer.x - offset }
        if centre.y + side / 2 > screen.maxY { centre.y = pointer.y - offset }
        centre.x = min(max(centre.x, screen.minX + side / 2), screen.maxX - side / 2)
        centre.y = min(max(centre.y, screen.minY + side / 2), screen.maxY - side / 2)
        return NSRect(
            x: (centre.x - side / 2).rounded(), y: (centre.y - side / 2).rounded(),
            width: side, height: side)
    }

    private func build() {
        let panel = Panel(
            contentRect: NSRect(x: 0, y: 0, width: Self.side, height: Self.side),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        // Over a menu that a long press has opened, and under nothing but the pointer.
        // After `isFloatingPanel`, which sets a level of its own.
        panel.isFloatingPanel = true
        panel.level = .popUpMenu
        panel.hidesOnDeactivate = false
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        // The release has to reach what was pressed, not this.
        panel.ignoresMouseEvents = true
        panel.animationBehavior = .none
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary]
        let hosting = NSHostingView(rootView: clock)
        hosting.sizingOptions = []
        hosting.frame = NSRect(x: 0, y: 0, width: Self.side, height: Self.side)
        hosting.autoresizingMask = [.width, .height]
        panel.contentView = hosting
        self.panel = panel
        self.hosting = hosting
    }
}
