import AppKit
import SayingTypeCore

/// Shows what was just dictated, so that nothing a person said can disappear without trace.
///
/// This exists because of a specific failure. Insertion at the cursor can fail quietly: the
/// focused element refuses the write, or the paste lands somewhere unexpected, or the target
/// application takes only part of a long sentence. From the user's side all of those look
/// identical, and identical to the recogniser having heard nothing at all. Without a way to
/// see the text, a person cannot tell a recognition problem from an insertion problem, and
/// the sentence they just spoke is simply gone.
///
/// So the result is always shown, with the recognised text beside the corrected text, and a
/// copy button. The recognised text is there because the difference between the two is the
/// only way to see whether a wrong word came from mishearing or from a correction that
/// should not have fired.
///
/// It is shown briefly. It used to stay for twelve seconds, and for those twelve seconds
/// it sat over the window being typed into, after every sentence. A glance is what it is
/// for; the sentence itself is kept in the menu's history, which is where to go for one
/// that went astray. Resting the pointer on the panel holds it, so its buttons can still
/// be reached.
///
/// Like the recording indicator, this must not take focus. Unlike the indicator it has a
/// button, so it accepts mouse events: a non-activating panel can be clicked without
/// bringing the application forward, which is what lets Copy work while the insertion point
/// stays wherever the person was typing.
@MainActor
final class ResultPanel {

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

    /// How long a result stays on screen, in seconds.
    ///
    /// Long enough to see that the sentence went in, and no longer. A problem stays
    /// longer, because it comes with a reason that has to be read, and because it is rare.
    static func stay(for outcome: Outcome) -> Double {
        outcome.isProblem ? 4 : 1.5
    }

    /// How long it stays once the pointer has left it, or a button has been pressed.
    private static let lingering = 1.5

    private var panel: Panel?
    private let headline = NSTextField(labelWithString: "")
    private let reason = NSTextField(wrappingLabelWithString: "")
    private let corrected = NSTextField(wrappingLabelWithString: "")
    private let heard = NSTextField(wrappingLabelWithString: "")
    private let changes = NSTextField(labelWithString: "")
    private let copyButton = NSButton()
    private let settingsButton = NSButton()
    private var dismissWork: DispatchWorkItem?

    private var text = ""
    var onInsertAgain: ((String) -> Void)?
    var onOpenSettings: (() -> Void)?

    /// - Parameters:
    ///   - recognised: what the engine returned, before the dictionary and the rules.
    ///   - result: what the pipeline produced.
    ///   - outcome: how it ended, which decides the headline.
    ///   - seconds: how long to stay. Left out, it is the brief stay a fresh result gets;
    ///     someone who asked to see the last result again is given longer.
    func show(
        recognised: String, result: AnnotatedText, outcome: Outcome, staying seconds: Double? = nil
    ) {
        if panel == nil { build() }
        text = result.rendered

        headline.stringValue = outcome.headline
        headline.textColor = outcome.isProblem ? .systemOrange : .secondaryLabelColor
        // Why it failed, not just that it failed. Without this the three insertion
        // failures look identical on screen, and they need completely different fixes.
        reason.stringValue = outcome.detail
        reason.isHidden = outcome.detail.isEmpty
        // Telling someone which System Settings pane to open is worse than opening it. This
        // appears only for the failure a setting can actually fix.
        settingsButton.isHidden = !outcome.needsPermission
        corrected.stringValue = result.rendered

        // Only worth showing when it differs; otherwise it is noise.
        let trimmed = recognised.trimmingCharacters(in: .whitespacesAndNewlines)
        let differs = trimmed != result.rendered
        heard.stringValue = differs ? "聽到：\(trimmed)" : ""
        heard.isHidden = !differs

        let edits = result.segments.filter(\.isChange).count
        let suggestions = result.suggestions.count
        var parts: [String] = []
        if edits > 0 { parts.append("修正 \(edits) 處") }
        if suggestions > 0 { parts.append("建議 \(suggestions) 處") }
        parts.append("\(result.rendered.count) 字")
        changes.stringValue = parts.joined(separator: "・")

        position()
        panel?.orderFrontRegardless()
        scheduleDismiss(after: seconds ?? Self.stay(for: outcome))
    }

    enum Outcome {
        case inserted
        case copiedBecauseInsertionFailed(reason: String, needsPermission: Bool)
        case nothingHeard(reason: String)

        var headline: String {
            switch self {
            case .inserted: "已輸入"
            case .copiedBecauseInsertionFailed: "無法輸入到游標，已複製到剪貼簿"
            case .nothingHeard: "沒有聽到內容"
            }
        }

        /// Whether a System Settings pane would fix this, which is the only case worth
        /// offering a shortcut to.
        var needsPermission: Bool {
            if case .copiedBecauseInsertionFailed(_, let needs) = self { return needs }
            return false
        }

        var isProblem: Bool {
            switch self {
            case .inserted: false
            case .copiedBecauseInsertionFailed, .nothingHeard: true
            }
        }

        /// The actionable half. `headline` says what happened; this says why, because the
        /// three ways insertion can fail are indistinguishable on screen otherwise and each
        /// one needs a different thing done about it.
        var detail: String {
            switch self {
            case .inserted: ""
            case .copiedBecauseInsertionFailed(let why, _): why
            case .nothingHeard(let why): why
            }
        }
    }

    func hide() {
        dismissWork?.cancel()
        panel?.orderOut(nil)
    }

    private func scheduleDismiss(after seconds: Double) {
        dismissWork?.cancel()
        let work = DispatchWorkItem { [weak self] in self?.panel?.orderOut(nil) }
        dismissWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + seconds, execute: work)
    }

    // MARK: - Actions

    @objc private func copyToClipboard() {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
        copyButton.title = "已複製"
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { [weak self] in
            self?.copyButton.title = "複製"
        }
        scheduleDismiss(after: Self.lingering)
    }

    @objc private func openSettings() {
        onOpenSettings?()
        scheduleDismiss(after: 2)
    }

    @objc private func insertAgain() {
        onInsertAgain?(text)
        scheduleDismiss(after: 2)
    }

    @objc private func dismiss() {
        hide()
    }

    // MARK: - Construction

    private func build() {
        let panel = Panel(
            contentRect: NSRect(x: 0, y: 0, width: 420, height: 180),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        panel.level = .floating
        panel.isFloatingPanel = true
        panel.hidesOnDeactivate = false
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary]

        let background = Background()
        // Held while the pointer is on it, so that a panel that leaves in a moment can
        // still be read, and its buttons reached, by someone who wants to.
        background.onHover = { [weak self] inside in
            if inside {
                self?.dismissWork?.cancel()
            } else {
                self?.scheduleDismiss(after: Self.lingering)
            }
        }
        background.material = .hudWindow
        background.state = .active
        background.blendingMode = .behindWindow
        background.wantsLayer = true
        background.layer?.cornerRadius = 12
        background.layer?.masksToBounds = true

        headline.font = .systemFont(ofSize: 11, weight: .semibold)
        reason.font = .systemFont(ofSize: 11)
        reason.textColor = .secondaryLabelColor
        reason.isSelectable = true
        corrected.font = .systemFont(ofSize: 14)
        corrected.textColor = .labelColor
        corrected.isSelectable = true
        heard.font = .systemFont(ofSize: 11)
        heard.textColor = .tertiaryLabelColor
        heard.isSelectable = true
        changes.font = .systemFont(ofSize: 10)
        changes.textColor = .tertiaryLabelColor

        copyButton.title = "複製"
        copyButton.bezelStyle = .rounded
        copyButton.controlSize = .small
        copyButton.target = self
        copyButton.action = #selector(copyToClipboard)

        settingsButton.title = "開啟輔助使用設定"
        settingsButton.bezelStyle = .rounded
        settingsButton.controlSize = .small
        settingsButton.target = self
        settingsButton.action = #selector(openSettings)

        let insertButton = NSButton(
            title: "再輸入一次", target: self, action: #selector(insertAgain))
        insertButton.bezelStyle = .rounded
        insertButton.controlSize = .small

        let closeButton = NSButton(title: "關閉", target: self, action: #selector(dismiss))
        closeButton.bezelStyle = .rounded
        closeButton.controlSize = .small

        let buttons = NSStackView(views: [copyButton, settingsButton, insertButton, closeButton])
        buttons.orientation = .horizontal
        buttons.spacing = 8

        let stack = NSStackView(views: [headline, reason, corrected, heard, changes, buttons])
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 6
        stack.translatesAutoresizingMaskIntoConstraints = false
        stack.setHuggingPriority(.defaultHigh, for: .vertical)

        background.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.topAnchor.constraint(equalTo: background.topAnchor, constant: 12),
            stack.leadingAnchor.constraint(equalTo: background.leadingAnchor, constant: 14),
            stack.trailingAnchor.constraint(equalTo: background.trailingAnchor, constant: -14),
            stack.bottomAnchor.constraint(
                lessThanOrEqualTo: background.bottomAnchor, constant: -12),
            corrected.widthAnchor.constraint(equalToConstant: 392),
            heard.widthAnchor.constraint(equalToConstant: 392),
            reason.widthAnchor.constraint(equalToConstant: 392),
        ])

        panel.contentView = background
        self.panel = panel
    }

    /// Bottom centre of the screen the pointer is on, above where the recording indicator
    /// sits, and sized to whatever the text needs.
    private func position() {
        guard let panel, let content = panel.contentView else { return }
        content.layoutSubtreeIfNeeded()
        let height = content.fittingSize.height
        let screen =
            NSScreen.screens.first { $0.frame.contains(NSEvent.mouseLocation) } ?? NSScreen.main
        guard let visible = screen?.visibleFrame else { return }
        panel.setFrame(
            NSRect(
                x: visible.midX - 210,
                y: visible.minY + 150,
                width: 420,
                height: max(height, 90)
            ),
            display: true
        )
    }
}
