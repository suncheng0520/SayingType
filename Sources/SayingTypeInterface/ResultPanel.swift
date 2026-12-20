import AppKit
import SayingTypeCore
import SayingTypePlatform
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
    /// The short form: what happened and why, and nothing of the sentence. It is what is
    /// shown unasked, when something went wrong. The whole of it is for someone who asked.
    var isBrief: Bool

    init(
        id: Int, recognised: String, result: AnnotatedText, outcome: ResultPanel.Outcome,
        brief: Bool = false
    ) {
        self.id = id
        isBrief = brief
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
                if !content.isBrief {
                    Text(content.summary)
                        .font(.system(size: 11))
                        .foregroundStyle(.tertiary)
                }
            }
            if !content.detail.isEmpty {
                Text(content.detail)
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if showsSentence {
                // The whole sentence is in the menu's history; this is a glance at it.
                Text(content.text)
                    .font(.system(size: 15))
                    .lineLimit(6)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if let heard = content.heard, !content.isBrief {
                Text("聽到：\(heard)")
                    .font(.system(size: 11))
                    .foregroundStyle(.tertiary)
                    .lineLimit(3)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if showsSentence || content.needsPermission {
                HStack(spacing: 8) {
                    if showsSentence {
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

    /// The sentence and what can be done with it, which the short form leaves out: it is
    /// on the clipboard and in the history, and the panel is there to say why.
    private var showsSentence: Bool { !content.isBrief && !content.text.isEmpty }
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
/// Since 2026-12-19 it is not shown at all for a sentence that went where it should.
/// The person who uses this asked why so much was put in front of them after every
/// sentence when the sentence was already in the page: a word that it went in, and gone.
/// So that is what success gets, in the indicator (`Outcome.ending`), and this panel is
/// for what went wrong, in a short form that says what and why, and for someone who asks
/// to see the last sentence again, who gets all of it.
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
        /// Nothing was recognised. `microphoneSilent` is the one kind of nothing that is
        /// a fault: the recording had no signal in it at all.
        case nothingHeard(reason: String, microphoneSilent: Bool = false)

        var headline: String {
            switch self {
            case .inserted: "已輸入"
            case .pasted: "已貼上"
            case .copiedBecauseInsertionFailed: "輸入失敗，可到歷史記錄找回"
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

        /// What to put in front of a person when a dictation ends this way.
        ///
        /// A sentence that went in gets a word and no more. The sentence is in the page,
        /// which is where they are looking, and in the history. A paste is called a
        /// paste: it was sent and not seen to arrive, so it is not called a success.
        ///
        /// A sentence that did not reach the cursor is always said, whatever the
        /// setting: that is the one somebody needs to know about.
        ///
        /// One more thing can ride on a sentence that went in: that a file of the
        /// person's own was left out since they last heard of it. They have just saved
        /// it and said a sentence to try it, the sentence went in without their rule, and
        /// the only other sign is a line in the menu. It is said whatever the setting,
        /// and not on top of a failure, which has its own reason to give; whoever asked
        /// goes on owing it until a sentence goes in.
        ///
        /// Nothing heard is said too, whatever the setting, and in as few words: a key
        /// held with nothing said is no failure, and whoever did speak wants to know why
        /// there is no text. It was 辨識失敗 for three seconds, which it was not. Only a
        /// microphone that gave no signal at all gets the panel, because that one has a
        /// reason to read and something to do about it.
        ///
        /// And one before that: that the recording reached its limit. The sentence went
        /// in and the end of what they said is not in it, which nothing on the page says.
        /// It is said whatever the setting, and first; the file can wait a sentence.
        ///
        /// - Parameters:
        ///   - showingNotices: the setting that a person may switch off.
        ///   - filesLeftOut: whether there is such a file to tell them of.
        ///   - limit: the limit the recording was ended by, if it was.
        package func ending(
            showingNotices: Bool, filesLeftOut: Bool = false, limit: RecordingLimit? = nil
        ) -> Ending {
            let leftOut = "有個人字典或規則檔讀不進來，已略過。詳情在選單裡。"
            switch self {
            case .inserted:
                if let limit { return .warning("輸入成功。\(limit.reached)") }
                if filesLeftOut { return .warning("輸入成功。\(leftOut)") }
                return showingNotices ? .notice("輸入成功") : .nothing
            case .pasted:
                if let limit { return .warning("已貼上。\(limit.reached)") }
                if filesLeftOut { return .warning("已貼上。\(leftOut)") }
                return showingNotices ? .notice("已貼上") : .nothing
            case .copiedBecauseInsertionFailed:
                return .panel
            case .nothingHeard(_, let microphoneSilent):
                return microphoneSilent ? .panel : .remark(headline)
            }
        }

        /// The actionable half. `headline` says what happened; this says why, because the
        /// three ways insertion can fail are indistinguishable on screen otherwise and each
        /// one needs a different thing done about it.
        var detail: String {
            switch self {
            case .inserted, .pasted: ""
            case .copiedBecauseInsertionFailed(let why, _): why
            case .nothingHeard(let why, _): why
            }
        }
    }

    /// A recording that nothing was recognised in, and what its loudness says about why.
    ///
    /// Two unrelated faults both look like "nothing was heard". Either the microphone
    /// delivered no signal, in which case the loudest sample in the whole recording is
    /// near zero and the problem is a permission, a muted input or the wrong device; or
    /// it delivered sound the recogniser made nothing of, which is somebody not having
    /// spoken, or not loudly enough. Without the level there is no way to tell them
    /// apart, and they have nothing in common to do about them.
    package struct Silence: Equatable {
        package var seconds: Double
        /// The loudest sample, of a full scale of 1.
        package var peak: Float

        package init(samples: [Float], sampleRate: Double = AudioRecorder.sampleRate) {
            seconds = Double(samples.count) / sampleRate
            peak = samples.reduce(Float(0)) { max($0, abs($1)) }
        }

        /// The loudest sample of a recording with no signal in it stays under this.
        ///
        /// It was 0.004 while it only chose a sentence to explain with. Now it chooses
        /// between a few words and a panel, and a room with nobody speaking in it is
        /// hardly louder than that: over 25 recordings from one display's microphone
        /// the quietest quarter second peaked between 0.0043 and 0.0070. A device that
        /// is muted, or the wrong one, gives nothing at all.
        package static let noSignal: Float = 0.001

        /// No signal at all. A room with nobody speaking in it is louder than this.
        package var isMicrophoneSilent: Bool { peak < Self.noSignal }

        package var reason: String {
            let duration = String(format: "%.1f", seconds)
            if isMicrophoneSilent {
                return
                    "錄到 \(duration) 秒，但幾乎沒有聲音訊號（峰值 \(String(format: "%.4f", peak))）。"
                    + "可能是沒有麥克風權限、輸入裝置選錯，或該裝置靜音。"
            }
            if peak < 0.03 {
                return
                    "錄到 \(duration) 秒，訊號很微弱（峰值 \(String(format: "%.3f", peak))）。"
                    + "可能離麥克風太遠，或輸入音量太低。"
            }
            return
                "錄到 \(duration) 秒、音量正常（峰值 \(String(format: "%.2f", peak))），"
                + "但辨識結果是空的。"
        }

        package var outcome: Outcome {
            .nothingHeard(reason: reason, microphoneSilent: isMicrophoneSilent)
        }
    }

    /// What a person is shown when a dictation ends.
    package enum Ending: Equatable {
        /// The indicator goes and nothing takes its place.
        case nothing
        /// A word in the indicator, which then rises and is gone.
        case notice(String)
        /// A line in the indicator that stays long enough to read, because it carries
        /// something that needs doing.
        case warning(String)
        /// A few words in the indicator for what is neither good news nor a fault: said,
        /// and gone.
        case remark(String)
        /// The panel, in its short form, with the reason.
        case panel
    }

    /// How long the word that a sentence went in stays before it goes.
    package static let noticeStay = 0.8

    /// How long a remark stays. Longer than good news, which is expected and only has
    /// to be glimpsed; this is not what the person thought would happen.
    package static let remarkStay = 1.5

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
    ///   - brief: the short form, for a problem shown unasked. Somebody who asked to see
    ///     the last sentence gets the whole of it.
    package func show(
        recognised: String, result: AnnotatedText, outcome: Outcome,
        staying seconds: Double? = nil, brief: Bool = false
    ) {
        shown += 1
        text = result.rendered
        let content = ResultContent(
            id: shown, recognised: recognised, result: result, outcome: outcome, brief: brief)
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
