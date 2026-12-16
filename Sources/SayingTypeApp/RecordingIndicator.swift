import AppKit

/// A small panel that says SayingType is listening.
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
@MainActor
final class RecordingIndicator {

    private final class Panel: NSPanel {
        override var canBecomeKey: Bool { false }
        override var canBecomeMain: Bool { false }
    }

    private var panel: Panel?
    private let label = NSTextField(labelWithString: "")
    private let level = NSLevelIndicator()

    /// - Parameter ending: how to finish, such as "放開右 ⌘ 結束".
    func show(ending: String) {
        if panel == nil { build() }
        label.stringValue = "聽寫中・\(ending)・Esc 取消"
        level.doubleValue = 0
        position()
        panel?.orderFrontRegardless()
    }

    func update(peak: Float) {
        level.doubleValue = min(1, Double(peak) * 3)
    }

    func show(message: String) {
        if panel == nil { build() }
        label.stringValue = message
        position()
        panel?.orderFrontRegardless()
    }

    func hide() {
        panel?.orderOut(nil)
    }

    private func build() {
        let panel = Panel(
            contentRect: NSRect(x: 0, y: 0, width: 260, height: 56),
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
        label.translatesAutoresizingMaskIntoConstraints = false

        level.levelIndicatorStyle = .continuousCapacity
        level.minValue = 0
        level.maxValue = 1
        level.translatesAutoresizingMaskIntoConstraints = false

        background.addSubview(label)
        background.addSubview(level)
        NSLayoutConstraint.activate([
            label.topAnchor.constraint(equalTo: background.topAnchor, constant: 8),
            label.leadingAnchor.constraint(equalTo: background.leadingAnchor, constant: 12),
            label.trailingAnchor.constraint(equalTo: background.trailingAnchor, constant: -12),
            level.topAnchor.constraint(equalTo: label.bottomAnchor, constant: 6),
            level.leadingAnchor.constraint(equalTo: background.leadingAnchor, constant: 12),
            level.trailingAnchor.constraint(equalTo: background.trailingAnchor, constant: -12),
            level.heightAnchor.constraint(equalToConstant: 10),
        ])

        panel.contentView = background
        self.panel = panel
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
