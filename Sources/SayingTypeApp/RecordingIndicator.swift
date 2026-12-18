import AppKit

/// A small panel that says SayingType is listening, and shows the words as they come.
///
/// The one requirement that shapes everything here: it must never take focus. The whole
/// point is to put text where the user was already typing, and a window that activates moves
/// the insertion point to itself, so a HUD that steals focus does not merely look wrong, it
/// breaks the feature.
///
/// Three things together make that true, and all three are needed. `.nonactivatingPanel`
/// stops the panel activating the application. `canBecomeKey` returning false stops it taking
/// keyboard focus if something tries to give it. And `ignoresMouseEvents` means a click
/// passes through to whatever is underneath rather than raising us.
///
/// It has two sizes. The small one is a line of status and a level meter. The wide one
/// adds two lines for the text so far, and keeps that room from the first moment of a
/// recording, before there are any words, so the panel does not jump when they arrive.
@MainActor
final class RecordingIndicator {

    private final class Panel: NSPanel {
        override var canBecomeKey: Bool { false }
        override var canBecomeMain: Bool { false }
    }

    /// How much text the wide panel is given, in the columns `LivePreview.ending` counts:
    /// two for a Han character, one for a Latin letter.
    ///
    /// Two lines of this width hold 54 columns each at this size. The allowance is short
    /// of that because the count is an estimate, Latin letters being of every width, and
    /// because text that overflows is cut at its end, which is the part being read.
    static let previewColumns = 88

    private static let compact = NSSize(width: 260, height: 56)
    private static let wide = NSSize(width: 440, height: 104)

    private var panel: Panel?
    private let label = NSTextField(labelWithString: "")
    private let level = NSLevelIndicator()
    private let preview = NSTextField(wrappingLabelWithString: "")
    private var isWide = false

    /// Shows that a recording has begun.
    ///
    /// - Parameters:
    ///   - ending: how to finish, such as "放開右 ⌘ 結束".
    ///   - previewing: whether the words will be shown as they are said.
    func show(ending: String, previewing: Bool = false) {
        if panel == nil { build() }
        label.stringValue = "聽寫中・\(ending)・Esc 取消"
        level.doubleValue = 0
        preview.stringValue = ""
        resize(wide: previewing)
        panel?.orderFrontRegardless()
    }

    func update(peak: Float) {
        level.doubleValue = min(1, Double(peak) * 3)
    }

    /// The text so far, already cut to fit; see `previewColumns`.
    func update(preview text: String) {
        guard isWide else { return }
        preview.stringValue = text
    }

    /// Changes the line of status and nothing else, so the words stay where they are.
    func setStatus(_ message: String) {
        guard panel?.isVisible == true else {
            show(message: message)
            return
        }
        label.stringValue = message
    }

    /// A notice on its own, in the small panel.
    func show(message: String) {
        if panel == nil { build() }
        label.stringValue = message
        preview.stringValue = ""
        resize(wide: false)
        panel?.orderFrontRegardless()
    }

    func hide() {
        panel?.orderOut(nil)
    }

    private func build() {
        let panel = Panel(
            contentRect: NSRect(origin: .zero, size: Self.compact),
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
        panel.ignoresMouseEvents = true
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary]

        let background = NSVisualEffectView(frame: panel.contentView!.bounds)
        background.autoresizingMask = [.width, .height]
        background.material = .hudWindow
        background.state = .active
        background.blendingMode = .behindWindow
        background.wantsLayer = true
        background.layer?.cornerRadius = 12
        background.layer?.masksToBounds = true

        label.font = .systemFont(ofSize: 13, weight: .medium)
        label.textColor = .labelColor
        label.alignment = .center
        label.lineBreakMode = .byTruncatingTail
        label.translatesAutoresizingMaskIntoConstraints = false

        level.levelIndicatorStyle = .continuousCapacity
        level.minValue = 0
        level.maxValue = 1
        level.translatesAutoresizingMaskIntoConstraints = false

        preview.font = .systemFont(ofSize: 15)
        preview.textColor = .labelColor
        preview.alignment = .left
        preview.maximumNumberOfLines = 2
        // If the estimate of what fits was wrong, lose the beginning and not the end.
        preview.lineBreakMode = .byTruncatingHead
        preview.cell?.wraps = true
        preview.isSelectable = false
        preview.isHidden = true
        preview.translatesAutoresizingMaskIntoConstraints = false
        preview.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        preview.setContentCompressionResistancePriority(.defaultLow, for: .vertical)

        background.addSubview(label)
        background.addSubview(level)
        background.addSubview(preview)
        NSLayoutConstraint.activate([
            label.topAnchor.constraint(equalTo: background.topAnchor, constant: 8),
            label.leadingAnchor.constraint(equalTo: background.leadingAnchor, constant: 12),
            label.trailingAnchor.constraint(equalTo: background.trailingAnchor, constant: -12),
            level.topAnchor.constraint(equalTo: label.bottomAnchor, constant: 6),
            level.leadingAnchor.constraint(equalTo: background.leadingAnchor, constant: 12),
            level.trailingAnchor.constraint(equalTo: background.trailingAnchor, constant: -12),
            level.heightAnchor.constraint(equalToConstant: 10),
            preview.topAnchor.constraint(equalTo: level.bottomAnchor, constant: 8),
            preview.leadingAnchor.constraint(equalTo: background.leadingAnchor, constant: 14),
            preview.trailingAnchor.constraint(equalTo: background.trailingAnchor, constant: -14),
            preview.bottomAnchor.constraint(
                lessThanOrEqualTo: background.bottomAnchor, constant: -8),
        ])

        panel.contentView = background
        self.panel = panel
    }

    private func resize(wide: Bool) {
        isWide = wide
        preview.isHidden = !wide
        panel?.setContentSize(wide ? Self.wide : Self.compact)
        position()
    }

    /// Near the bottom of the screen the pointer is on, out of the way of what is being
    /// written.
    private func position() {
        guard let panel else { return }
        let screen =
            NSScreen.screens.first { $0.frame.contains(NSEvent.mouseLocation) }
            ?? NSScreen.main
        guard let frame = screen?.visibleFrame else { return }
        let size = panel.frame.size
        panel.setFrameOrigin(
            NSPoint(
                x: frame.midX - size.width / 2,
                y: frame.minY + 120
            )
        )
    }
}
