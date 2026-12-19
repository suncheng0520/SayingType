import AppKit
import SayingTypeCore
import SwiftUI

/// What the result panel says about one utterance.
struct ResultContent: Equatable {
    /// Changes with every utterance, so that "copied" does not carry over to the next.
    var id: Int
    var headline: String
    var isProblem: Bool
    /// Why it failed, when it did. Empty otherwise.
    var detail: String
    var text: String
    /// What the engine returned, when the dictionary and the rules changed it.
    var heard: String?
    var summary: String
    var needsPermission: Bool

    init(id: Int, recognised: String, result: AnnotatedText, outcome: ResultPanel.Outcome) {
        self.id = id
        headline = outcome.headline
        isProblem = outcome.isProblem
        // Why it failed, not just that it failed. Without this the three insertion
        // failures look identical on screen, and they need completely different fixes.
        detail = outcome.detail
        text = result.rendered
        needsPermission = outcome.needsPermission

        // Only worth showing when it differs; otherwise it is noise.
        let trimmed = recognised.trimmingCharacters(in: .whitespacesAndNewlines)
        heard = trimmed == result.rendered || trimmed.isEmpty ? nil : trimmed

        let edits = result.segments.filter(\.isChange).count
        let suggestions = result.suggestions.count
        var parts: [String] = []
        if edits > 0 { parts.append("修正 \(edits) 處") }
        if suggestions > 0 { parts.append("建議 \(suggestions) 處") }
        if !result.rendered.isEmpty { parts.append("\(result.rendered.count) 字") }
        summary = parts.joined(separator: "・")
    }
}

struct ResultActions {
    var copy: () -> Void = {}
    var insertAgain: () -> Void = {}
    var openSettings: () -> Void = {}
    var close: () -> Void = {}
}

struct ResultView: View {
    static let width: CGFloat = 420

    let content: ResultContent
    let actions: ResultActions
    @State private var copied = false

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                Image(
                    systemName: content.isProblem
                        ? "exclamationmark.triangle.fill" : "checkmark.circle.fill"
                )
                .foregroundStyle(
                    Color(nsColor: content.isProblem ? .systemOrange : .systemGreen))
                Text(content.headline)
                    .font(.system(size: 12, weight: .semibold))
                Spacer(minLength: 8)
                Text(content.summary)
                    .font(.system(size: 11))
                    .foregroundStyle(.tertiary)
            }
            if !content.detail.isEmpty {
                Text(content.detail)
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if !content.text.isEmpty {
                // The whole sentence is in the menu's history; this is a glance at it.
                Text(content.text)
                    .font(.system(size: 15))
                    .lineLimit(6)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if let heard = content.heard {
                Text("聽到：\(heard)")
                    .font(.system(size: 11))
                    .foregroundStyle(.tertiary)
                    .lineLimit(3)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if !content.text.isEmpty || content.needsPermission {
                HStack(spacing: 8) {
                    if !content.text.isEmpty {
                        Button(copied ? "已複製" : "複製") {
                            actions.copy()
                            copied = true
                        }
                        Button("再輸入一次", action: actions.insertAgain)
                    }
                    if content.needsPermission {
                        // Telling someone which System Settings pane to open is worse
                        // than opening it.
                        Button("開啟輔助使用設定", action: actions.openSettings)
                    }
                    Spacer(minLength: 8)
                    Button("關閉", action: actions.close)
                }
                .controlSize(.small)
                .padding(.top, 2)
            }
        }
        .padding(14)
        .frame(width: Self.width, alignment: .leading)
        // A new utterance is a new view, so nothing said about the last one stays.
        .id(content.id)
    }
}

/// Shows what was just dictated, so that nothing a person said can disappear without trace.
///
/// This exists because of a specific failure. Insertion at the cursor can fail quietly: the
/// focused element refuses the write, or the paste lands somewhere unexpected, or the target
/// application takes only part of a long sentence. From the user's side all of those look
/// identical, and identical to the recogniser having heard nothing at all. Without a way to
/// see the text, a person cannot tell a recognition problem from an insertion problem.
///
/// So the result is shown, with the recognised text beside the corrected text when the two
/// differ, because that difference is the only way to see whether a wrong word came from
/// mishearing or from a correction that should not have fired.
///
/// It is shown briefly. It used to stay for twelve seconds, and for those twelve seconds
/// it sat over the window being typed into, after every sentence. A glance is what it is
/// for; the sentence itself is kept in the menu's history, which is where to go for one
/// that went astray. Resting the pointer on the panel holds it, so its buttons can still
/// be reached.
///
/// Like the recording indicator, this must not take focus. Unlike the indicator it has
/// buttons, so it accepts clicks: a non-activating panel can be clicked without bringing
/// the application forward, which is what lets Copy work while the insertion point stays
/// wherever the person was typing.
@MainActor
package final class ResultPanel {

    package enum Outcome: Equatable {
        /// Written at the cursor, and seen to have arrived.
        case inserted
        /// Pasted. It was sent to whatever had the keyboard, and not seen to arrive.
        case pasted
        case copiedBecauseInsertionFailed(reason: String, needsPermission: Bool)
        case nothingHeard(reason: String)

        var headline: String {
            switch self {
            case .inserted: "已輸入"
            case .pasted: "已貼上"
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

        package var isProblem: Bool {
            switch self {
            case .inserted, .pasted: false
            case .copiedBecauseInsertionFailed, .nothingHeard: true
            }
        }

        /// The actionable half. `headline` says what happened; this says why, because the
        /// three ways insertion can fail are indistinguishable on screen otherwise and each
        /// one needs a different thing done about it.
        var detail: String {
            switch self {
            case .inserted, .pasted: ""
            case .copiedBecauseInsertionFailed(let why, _): why
            case .nothingHeard(let why): why
            }
        }
    }

    /// How long a result stays on screen, in seconds.
    ///
    /// Long enough to see that the sentence went in, and no longer. A problem stays
    /// longer, because it comes with a reason that has to be read, and because it is rare.
    package static func stay(for outcome: Outcome) -> Double {
        outcome.isProblem ? 4 : 1.5
    }

    /// How long it stays once the pointer has left it, or a button has been pressed.
    private static let lingering = 1.5

    let panel = FloatingPanel<ResultView>(takesClicks: true)
    private var dismissWork: DispatchWorkItem?
    private var text = ""
    private var shown = 0

    package var onInsertAgain: ((String) -> Void)?
    package var onOpenSettings: (() -> Void)?

    package init() {
        // Held while the pointer is on it, so that a panel that leaves in a moment can
        // still be read, and its buttons reached, by someone who wants to.
        panel.onHover = { [weak self] inside in
            if inside {
                self?.dismissWork?.cancel()
            } else {
                self?.scheduleDismiss(after: Self.lingering)
            }
        }
    }

    /// - Parameters:
    ///   - recognised: what the engine returned, before the dictionary and the rules.
    ///   - result: what the pipeline produced.
    ///   - outcome: how it ended, which decides the headline.
    ///   - seconds: how long to stay. Left out, it is the brief stay a fresh result gets;
    ///     someone who asked to see the last result again is given longer.
    package func show(
        recognised: String, result: AnnotatedText, outcome: Outcome, staying seconds: Double? = nil
    ) {
        shown += 1
        text = result.rendered
        let content = ResultContent(
            id: shown, recognised: recognised, result: result, outcome: outcome)
        let actions = ResultActions(
            copy: { [weak self] in self?.copyToClipboard() },
            insertAgain: { [weak self] in
                guard let self else { return }
                self.onInsertAgain?(self.text)
                self.scheduleDismiss(after: 2)
            },
            openSettings: { [weak self] in
                self?.onOpenSettings?()
                self?.scheduleDismiss(after: 2)
            },
            close: { [weak self] in self?.hide() }
        )
        panel.show(ResultView(content: content, actions: actions), cornerRadius: 16)
        scheduleDismiss(after: seconds ?? Self.stay(for: outcome))
    }

    package func hide() {
        dismissWork?.cancel()
        panel.hide()
    }

    private func scheduleDismiss(after seconds: Double) {
        dismissWork?.cancel()
        let work = DispatchWorkItem { [weak self] in self?.panel.hide() }
        dismissWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + seconds, execute: work)
    }

    private func copyToClipboard() {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
        scheduleDismiss(after: Self.lingering)
    }
}
