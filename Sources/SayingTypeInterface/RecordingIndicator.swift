import AppKit
import SwiftUI

/// What the indicator shows at one moment.
struct IndicatorContent: Equatable {

    enum Tone: Equatable {
        case plain, good, warning
    }

    enum Glyph: Equatable {
        /// The microphone's level over the last few moments, oldest first, each 0 to 1.
        case level([Float])
        /// Something is being worked out.
        case working
        /// An SF Symbol.
        case symbol(String, Tone)
    }

    var glyph: Glyph
    var status: String
    /// The words so far. Nil when no room is kept for them; empty when room is kept and
    /// nothing has been heard yet, so the panel does not jump when the first word arrives.
    var words: String?
    var width: CGFloat

    static let narrow: CGFloat = 280
    static let wide: CGFloat = 440
    static let padding: CGFloat = 16
    static let glyphWidth: CGFloat = 26
    static let spacing: CGFloat = 10
    static let statusSize: CGFloat = 13

    init(glyph: Glyph, status: String, words: String? = nil) {
        self.glyph = glyph
        self.status = status
        self.words = words
        width = Self.width(status: status, hasWords: words != nil)
    }

    /// Narrow, unless there are words to show or the status would not fit on one line.
    static func width(status: String, hasWords: Bool) -> CGFloat {
        if hasWords { return wide }
        let font = NSFont.systemFont(ofSize: statusSize, weight: .medium)
        let needed = (status as NSString).size(withAttributes: [.font: font]).width
        let room = narrow - 2 * padding - glyphWidth - spacing
        return needed.rounded(.up) <= room ? narrow : wide
    }

    var cornerRadius: CGFloat { words == nil ? 18 : 16 }
}

struct IndicatorView: View {
    let content: IndicatorContent

    var body: some View {
        VStack(alignment: .leading, spacing: 9) {
            HStack(alignment: .center, spacing: IndicatorContent.spacing) {
                glyph
                    .frame(width: IndicatorContent.glyphWidth, height: 20)
                Text(content.status)
                    .font(.system(size: IndicatorContent.statusSize, weight: .medium))
                    .foregroundStyle(content.words == nil ? Color.primary : Color.secondary)
                    .lineLimit(3)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            if let words = content.words {
                Text(words)
                    .font(.system(size: 15))
                    .foregroundStyle(Color.primary)
                    .lineLimit(2, reservesSpace: true)
                    // If the estimate of what fits was wrong, lose the beginning and not
                    // the end, which is the part being read.
                    .truncationMode(.head)
                    .frame(maxWidth: .infinity, alignment: .topLeading)
            }
        }
        .padding(.horizontal, IndicatorContent.padding)
        .padding(.vertical, 12)
        .frame(width: content.width)
    }

    @ViewBuilder private var glyph: some View {
        switch content.glyph {
        case .level(let levels):
            LevelBars(levels: levels)
        case .working:
            ProgressView()
                .controlSize(.small)
        case .symbol(let name, let tone):
            Image(systemName: name)
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(Self.colour(of: tone))
        }
    }

    static func colour(of tone: IndicatorContent.Tone) -> Color {
        switch tone {
        case .plain: Color.secondary
        case .good: Color(nsColor: .systemGreen)
        case .warning: Color(nsColor: .systemOrange)
        }
    }
}

/// A few bars that move with the voice. An indicator that does not move cannot be told
/// from a broken microphone, so they also move a little with the room.
struct LevelBars: View {
    let levels: [Float]

    var body: some View {
        HStack(alignment: .center, spacing: 2.5) {
            ForEach(levels.indices, id: \.self) { index in
                Capsule()
                    .fill(Color(nsColor: .systemRed))
                    .frame(width: 3, height: 4 + 16 * CGFloat(levels[index]))
            }
        }
        .animation(.linear(duration: 0.08), value: levels)
    }
}

/// A small panel that says SayingType is listening, and shows the words as they come.
///
/// It has two widths. The narrow one is a line of status beside the level. The wide one
/// adds two lines for the text so far, and keeps that room from the first moment of a
/// recording, before there are any words, so the panel does not jump when they arrive.
/// It never takes focus and never takes a click; see `FloatingPanel`.
@MainActor
package final class RecordingIndicator {

    package enum Tone {
        case plain, good, warning
    }

    /// How much text the wide panel is given, in the columns `LivePreview.ending` counts:
    /// two for a Han character, one for a Latin letter.
    ///
    /// Two lines of this width hold 54 columns each at this size. The allowance is short
    /// of that because the count is an estimate, Latin letters being of every width, and
    /// because text that overflows is cut, which nobody should have to read around.
    package static let previewColumns = 88

    private static let bars = 5

    let panel = FloatingPanel<IndicatorView>(takesClicks: false)
    private var levels = [Float](repeating: 0, count: RecordingIndicator.bars)
    private var content = IndicatorContent(glyph: .working, status: "")

    package init() {}

    /// Shows that a recording has begun.
    ///
    /// - Parameters:
    ///   - ending: how to finish, such as "放開右 ⌘ 結束".
    ///   - previewing: whether the words will be shown as they are said.
    package func show(ending: String, previewing: Bool = false) {
        levels = [Float](repeating: 0, count: Self.bars)
        present(
            IndicatorContent(
                glyph: .level(levels),
                status: "\(ending)・Esc 取消",
                words: previewing ? "" : nil))
    }

    package func update(peak: Float) {
        guard case .level = content.glyph else { return }
        levels.removeFirst()
        levels.append(Self.height(ofPeak: peak))
        content.glyph = .level(levels)
        panel.redraw(IndicatorView(content: content))
    }

    /// How tall a bar is for a peak amplitude, from 0 to 1.
    ///
    /// A square root, because loudness is not heard in proportion to amplitude: a quiet
    /// room at 0.008 stands at 0.15, enough to see that the microphone is alive, and
    /// ordinary speech at 0.1 stands a little over half way.
    static func height(ofPeak peak: Float) -> Float {
        min(1, (max(0, peak) * 3).squareRoot())
    }

    /// The text so far, already cut to fit; see `previewColumns`.
    package func update(preview text: String) {
        guard content.words != nil, panel.isVisible else { return }
        content.words = text
        panel.redraw(IndicatorView(content: content))
    }

    /// Changes the line of status and nothing else, so the words stay where they are.
    package func setStatus(_ message: String) {
        guard panel.isVisible else {
            show(message: message)
            return
        }
        guard message != content.status else { return }
        present(IndicatorContent(glyph: content.glyph, status: message, words: content.words))
    }

    /// Says that something is being worked out, in place of the level. The words stay.
    package func setWorking(_ message: String) {
        present(IndicatorContent(glyph: .working, status: message, words: content.words))
    }

    /// A notice on its own.
    package func show(message: String, tone: Tone = .plain) {
        let glyph: IndicatorContent.Glyph =
            switch tone {
            case .plain: .symbol("info.circle.fill", .plain)
            case .good: .symbol("checkmark.circle.fill", .good)
            case .warning: .symbol("exclamationmark.triangle.fill", .warning)
            }
        present(IndicatorContent(glyph: glyph, status: message))
    }

    package func hide() {
        panel.hide()
    }

    private func present(_ next: IndicatorContent) {
        content = next
        panel.show(IndicatorView(content: next), cornerRadius: next.cornerRadius)
    }
}
