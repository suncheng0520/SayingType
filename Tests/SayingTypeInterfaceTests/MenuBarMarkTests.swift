import AppKit
import Foundation
import Testing

@testable import SayingTypeInterface

@Suite("The logo's mark in the menu bar")
@MainActor
struct MenuBarMarkTests {

    /// `branding/Logo/Mark-White.svg`, found from this file as the core's tests find
    /// `dictionary/`.
    private var markFile: URL {
        URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("branding/Logo/Mark-White.svg")
    }

    @Test("the strokes are the logo file's own, word for word and in its order")
    func strokesAreTheLogoFiles() throws {
        // What holds the menu bar to the logo: a new logo changes the file, and this says
        // the six lines in the code have to change with it.
        let svg = try String(contentsOf: markFile, encoding: .utf8)
        let pattern = try NSRegularExpression(pattern: #"<path[^>]*\sd="([^"]+)""#)
        let found = pattern.matches(in: svg, range: NSRange(svg.startIndex..., in: svg)).map {
            String(svg[Range($0.range(at: 1), in: svg)!])
        }
        #expect(found.count == 6)
        #expect(MenuBarMark.strokes == found)
        #expect(svg.contains(#"stroke-width="44""#))
        #expect(MenuBarMark.strokeWidth == 44)
    }

    @Test("every stroke is drawn, and the mark stands where the logo has it")
    func thePathCoversTheMark() throws {
        let path = try #require(MenuBarMark.path(for: MenuBarMark.strokes))
        let bounds = path.boundingBoxOfPath
        // The short wave on the left, the second comma on the right, the tall wave at the
        // top and the foot of the y at the bottom, from the file's own numbers.
        #expect(bounds.minX == 146)
        #expect(bounds.maxX == 896)
        #expect(bounds.minY == 250)
        #expect(bounds.maxY == 829)
    }

    @Test("a command the drawing does not know is refused, not guessed at")
    func anUnknownCommandIsRefused() {
        // The logo uses eight commands. One that is not among them means the logo has
        // changed in a way this has not been taught, and a wrong mark is worse than none.
        #expect(MenuBarMark.path(for: ["M0 0 Q10 10 20 0"]) == nil)
        #expect(MenuBarMark.path(for: ["M0 0 V"]) == nil)
        #expect(MenuBarMark.path(for: ["V10"]) == nil)
        #expect(MenuBarMark.path(for: []) == nil)
    }

    @Test("the picture is a template of the height asked for, as wide as the mark is")
    func theImageIsATemplate() throws {
        let image = try #require(MenuBarMark.image(height: 16))
        // A template is drawn by the system in the menu bar's own colour, light or dark.
        #expect(image.isTemplate)
        #expect(image.size.height == 16)
        // 750 across and 579 down between the strokes' middles, and a stroke's width more
        // each way.
        #expect(abs(image.size.width - 16 * 794 / 623) < 0.01)
        #expect(image.accessibilityDescription == "SayingType")
    }

    @Test("something is drawn in the picture, and its corners are left empty")
    func theImageHasInkInIt() throws {
        let image = try #require(MenuBarMark.image(height: 32))
        let width = Int(image.size.width.rounded(.up))
        let bitmap = try #require(
            NSBitmapImageRep(
                bitmapDataPlanes: nil, pixelsWide: width, pixelsHigh: 32, bitsPerSample: 8,
                samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0))
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: bitmap)
        image.draw(in: NSRect(x: 0, y: 0, width: image.size.width, height: 32))
        NSGraphicsContext.restoreGraphicsState()

        var inked = 0
        for y in 0..<32 {
            for x in 0..<width where (bitmap.colorAt(x: x, y: y)?.alphaComponent ?? 0) > 0.5 {
                inked += 1
            }
        }
        // Six thin strokes: some of the picture, and nowhere near all of it.
        #expect(inked > 40)
        #expect(inked < width * 32 / 2)
        // The tall wave stands at the top of the picture, second stroke from the left;
        // the top right corner, above the commas, is empty.
        #expect((bitmap.colorAt(x: width - 1, y: 0)?.alphaComponent ?? 0) < 0.1)
    }

    private nonisolated static var folder: URL? {
        ProcessInfo.processInfo.environment["SAYINGTYPE_SNAPSHOTS"].map {
            URL(fileURLWithPath: $0, isDirectory: true)
        }
    }

    /// Draws the mark as a menu bar would, to be looked at: on a light bar and a dark
    /// one, at the height the app uses and one larger, twice over for a Retina screen,
    /// with a symbol of the system's and the character it replaced beside it for scale.
    /// Nothing can put a picture in the real menu bar from a test.
    @Test("the mark as a menu bar shows it", .enabled(if: MenuBarMarkTests.folder != nil))
    func snapshot() throws {
        let folder = try #require(Self.folder)
        let bar = NSSize(width: 220, height: 24)
        let bitmap = try #require(
            NSBitmapImageRep(
                bitmapDataPlanes: nil, pixelsWide: Int(bar.width) * 2,
                pixelsHigh: Int(bar.height) * 4, bitsPerSample: 8, samplesPerPixel: 4,
                hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0,
                bitsPerPixel: 0))
        bitmap.size = NSSize(width: bar.width, height: bar.height * 2)
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: bitmap)
        for (row, dark) in [false, true].enumerated() {
            let ink: NSColor = dark ? .white : .black
            let origin = CGFloat(row) * bar.height
            (dark ? NSColor(white: 0.16, alpha: 1) : NSColor(white: 0.93, alpha: 1)).setFill()
            NSRect(x: 0, y: origin, width: bar.width, height: bar.height).fill()

            var x: CGFloat = 12
            func place(_ image: NSImage) {
                // A template is filled with the bar's colour through its own shape.
                let tinted = NSImage(size: image.size, flipped: false) { rect in
                    image.draw(in: rect)
                    ink.set()
                    rect.fill(using: .sourceAtop)
                    return true
                }
                let y = origin + (bar.height - image.size.height) / 2
                tinted.draw(in: NSRect(origin: NSPoint(x: x, y: y), size: image.size))
                x += image.size.width + 16
            }
            try place(#require(MenuBarMark.image(height: 16)))
            try place(#require(MenuBarMark.image(height: 18)))
            if let symbol = NSImage(systemSymbolName: "mic", accessibilityDescription: nil) {
                place(symbol)
            }
            if let symbol = NSImage(systemSymbolName: "wifi", accessibilityDescription: nil) {
                place(symbol)
            }
            let text = NSAttributedString(
                string: "聽",
                attributes: [.font: NSFont.menuBarFont(ofSize: 0), .foregroundColor: ink])
            text.draw(at: NSPoint(x: x, y: origin + (bar.height - text.size().height) / 2))
        }
        NSGraphicsContext.restoreGraphicsState()
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let png = try #require(bitmap.representation(using: .png, properties: [:]))
        try png.write(to: folder.appendingPathComponent("menu-bar-mark.png"))
    }
}
