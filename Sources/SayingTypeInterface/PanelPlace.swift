import Foundation

/// Where a person has put a panel: the middle of its bottom edge, as a share of the part
/// of the screen that is free to use.
///
/// The middle of the bottom edge, because the panel is not always the same size. A notice
/// is narrow, a sentence with its words is wide and twice as tall, and both are to stand
/// in the same place, as they do where the panel stands of its own accord.
///
/// A share and not a number of points, because the panel appears on whichever screen the
/// pointer is on, and a place near the right edge of one is near the right edge of all.
package struct PanelPlace: Equatable, Sendable {
    /// From the left edge, 0, to the right, 1.
    package let x: Double
    /// From the bottom edge, 0, to the top, 1.
    package let y: Double

    package init(x: Double, y: Double) {
        self.x = min(1, max(0, x))
        self.y = min(1, max(0, y))
    }

    /// The place of a panel that stands at `frame` on a screen whose free part is
    /// `visible`.
    init(of frame: NSRect, in visible: NSRect) {
        self.init(
            x: visible.width > 0 ? (frame.midX - visible.minX) / visible.width : 0.5,
            y: visible.height > 0 ? (frame.minY - visible.minY) / visible.height : 0)
    }

    /// As it is kept between launches, or nil for anything that is not two numbers.
    package init?(stored: [Double]?) {
        guard let stored, stored.count == 2, stored.allSatisfy(\.isFinite) else { return nil }
        self.init(x: stored[0], y: stored[1])
    }

    package var stored: [Double] { [x, y] }

    /// Where a panel of this size stands, the whole of it on the screen.
    func frame(of size: NSSize, in visible: NSRect) -> NSRect {
        Self.keep(
            NSRect(
                x: visible.minX + x * visible.width - size.width / 2,
                y: visible.minY + y * visible.height,
                width: size.width,
                height: size.height),
            in: visible)
    }

    /// The same rectangle, moved as little as it takes for all of it to be within
    /// `visible`. One that is too large for it keeps its bottom left corner there.
    static func keep(_ frame: NSRect, in visible: NSRect) -> NSRect {
        var kept = frame
        kept.origin.x = max(visible.minX, min(frame.minX, visible.maxX - frame.width)).rounded()
        kept.origin.y = max(visible.minY, min(frame.minY, visible.maxY - frame.height)).rounded()
        return kept
    }
}
