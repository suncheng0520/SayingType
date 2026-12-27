import AppKit

/// The logo's mark, drawn for the menu bar.
///
/// The menu-bar item was the character 聽 until 2026-12-27, when the user had a logo made
/// and asked for it there. A picture in the menu bar is a template: the system draws it in
/// the bar's own colour, light or dark, so this is the mark's six strokes with nothing
/// behind them, which is what `branding/Logo/Mark-White.svg` holds.
///
/// **The strokes are that file's own path data, word for word**, and a test holds them to
/// the file, so the menu bar cannot drift from the logo: a new logo changes these six
/// lines. They are drawn here and not loaded from the bundle, because a file can be
/// missing, and an app whose only door is its menu-bar item cannot be reached without it.
public enum MenuBarMark {
    /// The `d` of each path in `Mark-White.svg`, in the file's order, in a canvas of 1024
    /// that counts downwards.
    public static let strokes: [String] = [
        "M146 400 V509",
        "M252 250 V634",
        "M358 401 V604",
        "M464 401 V655 c0 56 -15 79 -48 113 l-60 61",
        "M670 467 c0 -38 -27 -66 -60 -66 c-25 0 -44 19 -44 44 v44 c0 25 19 44 44 44 c33 0 60 -28 60 -66 Z M670 467 C670 539 648 590 586 634",
        "M896 461 c0 -33 -28 -60 -66 -60 c-38 0 -66 27 -66 60 c0 25 19 44 44 44 h44 c25 0 44 -19 44 -44 Z M896 461 C896 541 869 590 802 634",
    ]

    /// How wide every stroke is, in the same canvas. The ends and corners are round.
    public static let strokeWidth: CGFloat = 44

    /// The picture for the menu bar, or nil if the strokes cannot be read, in which case
    /// the caller shows something else.
    ///
    /// - Parameter height: in points. The bar is 24 high. At 18 a stroke is a point and a
    ///   quarter wide, which is about the weight of the system's own microphone symbol;
    ///   at 16 it was thinner than its neighbours. Drawn at both and looked at, light and
    ///   dark, by the snapshot in `MenuBarMarkTests`.
    public static func image(height: CGFloat = 18) -> NSImage? {
        guard let path = path(for: strokes), height > 0 else { return nil }
        // The strokes' middles, and half a stroke more on every side for their width.
        let drawn = path.boundingBoxOfPath.insetBy(dx: -strokeWidth / 2, dy: -strokeWidth / 2)
        guard drawn.height > 0 else { return nil }
        let scale = height / drawn.height
        let size = NSSize(width: drawn.width * scale, height: height)
        // Flipped, so that the canvas counts downwards as the file does. Drawn when it is
        // asked for and at the size asked, so it is sharp on any screen.
        let image = NSImage(size: size, flipped: true) { _ in
            guard let context = NSGraphicsContext.current?.cgContext else { return false }
            context.scaleBy(x: scale, y: scale)
            context.translateBy(x: -drawn.minX, y: -drawn.minY)
            context.addPath(path)
            context.setLineWidth(strokeWidth)
            context.setLineCap(.round)
            context.setLineJoin(.round)
            context.setStrokeColor(NSColor.black.cgColor)
            context.strokePath()
            return true
        }
        image.isTemplate = true
        image.accessibilityDescription = "SayingType"
        return image
    }

    /// The strokes as one path, in the file's own coordinates.
    ///
    /// It knows the eight commands the logo uses and no others. One it does not know is
    /// refused and nothing is drawn: a mark drawn wrongly is worse than none.
    static func path(for strokes: [String]) -> CGPath? {
        guard !strokes.isEmpty else { return nil }
        let path = CGMutablePath()
        for stroke in strokes {
            guard draw(stroke, into: path) else { return nil }
        }
        return path
    }

    private static func draw(_ stroke: String, into path: CGMutablePath) -> Bool {
        // A letter, then the numbers that are its own: `V509`, `c0 56 -15 79 -48 113`.
        var steps: [(command: Character, numbers: [CGFloat])] = []
        var number = ""
        func closeNumber() -> Bool {
            guard !number.isEmpty else { return true }
            guard let value = Double(number), !steps.isEmpty else { return false }
            steps[steps.count - 1].numbers.append(CGFloat(value))
            number = ""
            return true
        }
        for character in stroke {
            if character.isLetter {
                guard closeNumber() else { return false }
                steps.append((character, []))
            } else if character.isNumber || character == "." {
                number.append(character)
            } else if character == "-" {
                guard closeNumber() else { return false }
                number = "-"
            } else if character == " " || character == "," {
                guard closeNumber() else { return false }
            } else {
                return false
            }
        }
        guard closeNumber(), !steps.isEmpty else { return false }

        for step in steps {
            let n = step.numbers
            // A step before the first move has nowhere to start from.
            if step.command != "M", path.isEmpty { return false }
            let here = path.isEmpty ? CGPoint.zero : path.currentPoint
            switch (step.command, n.count) {
            case ("M", 2):
                path.move(to: CGPoint(x: n[0], y: n[1]))
            case ("L", 2):
                path.addLine(to: CGPoint(x: n[0], y: n[1]))
            case ("l", 2):
                path.addLine(to: CGPoint(x: here.x + n[0], y: here.y + n[1]))
            case ("V", 1):
                path.addLine(to: CGPoint(x: here.x, y: n[0]))
            case ("v", 1):
                path.addLine(to: CGPoint(x: here.x, y: here.y + n[0]))
            case ("H", 1):
                path.addLine(to: CGPoint(x: n[0], y: here.y))
            case ("h", 1):
                path.addLine(to: CGPoint(x: here.x + n[0], y: here.y))
            case ("C", 6):
                path.addCurve(
                    to: CGPoint(x: n[4], y: n[5]),
                    control1: CGPoint(x: n[0], y: n[1]),
                    control2: CGPoint(x: n[2], y: n[3]))
            case ("c", 6):
                path.addCurve(
                    to: CGPoint(x: here.x + n[4], y: here.y + n[5]),
                    control1: CGPoint(x: here.x + n[0], y: here.y + n[1]),
                    control2: CGPoint(x: here.x + n[2], y: here.y + n[3]))
            case ("Z", 0), ("z", 0):
                path.closeSubpath()
            default:
                return false
            }
        }
        return true
    }
}
