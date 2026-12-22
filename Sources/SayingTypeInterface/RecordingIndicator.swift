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
        /// The microphone has been asked for and is not listening yet.
        case opening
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
    /// Whether a stop symbol ends the line, for a recording that a click on the indicator
    /// ends: one begun with the mouse.
    var stops: Bool
    var width: CGFloat

    static let narrow: CGFloat = 280
    static let wide: CGFloat = 440
    /// A recording begun with the mouse: the level, how long, and the stop symbol. Room
    /// for 還剩 15 秒, its longest line, and about a third of the width that spelled out
    /// every way to end it.
    static let compact: CGFloat = 164
    static let stopWidth: CGFloat = 20
    static let padding: CGFloat = 16
    static let glyphWidth: CGFloat = 26
    static let spacing: CGFloat = 10
    static let statusSize: CGFloat = 13
    /// Room for two lines of words at their size, Han or Latin.
    static let wordsHeight: CGFloat = 40
    static let bars = 5
    static let stillBars = [Float](repeating: 0, count: bars)

    init(glyph: Glyph, status: String, words: String? = nil, stops: Bool = false) {
        self.glyph = glyph
        self.status = status
        self.words = words
        self.stops = stops
        width = Self.width(status: status, hasWords: words != nil, stops: stops)
    }

    /// Narrow, or compact with a stop symbol, unless there are words to show or the
    /// status would not fit on one line.
    static func width(status: String, hasWords: Bool, stops: Bool = false) -> CGFloat {
        if hasWords { return wide }
        let needed = (status as NSString).size(withAttributes: [.font: statusFont(stops: stops)])
            .width.rounded(.up)
        if stops { return needed <= room(in: compact, stops: true) ? compact : wide }
        return needed <= room(in: narrow, stops: false) ? narrow : wide
    }

    /// How wide the line of status may be in a panel of this width.
    static func room(in width: CGFloat, stops: Bool) -> CGFloat {
        width - 2 * padding - glyphWidth - spacing - (stops ? spacing + stopWidth : 0)
    }

    /// Figures that keep their width, where a clock is counting, so the line does not
    /// shiver every second.
    static func statusFont(stops: Bool) -> NSFont {
        stops
            ? .monospacedDigitSystemFont(ofSize: statusSize, weight: .medium)
            : .systemFont(ofSize: statusSize, weight: .medium)
    }

    var cornerRadius: CGFloat { words == nil ? 18 : 16 }

    /// The same, with another line of status, and never narrower than it was: a line that
    /// changes every second must not have the panel jump between its widths. Every line
    /// shown today fits the width it began with; this is what keeps the next one honest.
    func replacingStatus(with status: String) -> IndicatorContent {
        var next = IndicatorContent(glyph: glyph, status: status, words: words, stops: stops)
        next.width = max(next.width, width)
        return next
    }
}

struct IndicatorView: View {
    let content: IndicatorContent
    /// How much shows through the panel behind this, which is how much the words need
    /// something of their own to stand out against.
    var transparency: Double = 0
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        if transparency > 0 {
            // The colour of the panel that is no longer all there, close round every
            // letter.
            let edge = (scheme == .dark ? Color.black : Color.white).opacity(0.35 + transparency)
            lines
                .shadow(color: edge, radius: 1)
                .shadow(color: edge, radius: 3)
        } else {
            lines
        }
    }

    private var lines: some View {
        VStack(alignment: .leading, spacing: 9) {
            HStack(alignment: .center, spacing: IndicatorContent.spacing) {
                glyph
                    .frame(width: IndicatorContent.glyphWidth, height: 20)
                Text(content.status)
                    .font(
                        content.stops
                            ? .system(size: IndicatorContent.statusSize, weight: .medium)
                                .monospacedDigit()
                            : .system(size: IndicatorContent.statusSize, weight: .medium)
                    )
                    // Second to the words when there are any, unless it has a page showing
                    // through behind it, where grey cannot be read.
                    .foregroundStyle(
                        content.words == nil || transparency > 0 ? Color.primary : Color.secondary
                    )
                    .lineLimit(3)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
                if content.stops {
                    StopMark()
                        .frame(width: IndicatorContent.stopWidth, height: 20)
                }
            }
            if let words = content.words {
                Text(words)
                    .font(.system(size: 15))
                    .foregroundStyle(Color.primary)
                    .lineLimit(2)
                    // If the estimate of what fits was wrong, lose the beginning and not
                    // the end, which is the part being read.
                    .truncationMode(.head)
                    // A height that is stated, and not left to the text. Asked to keep
                    // room for two lines, text with nothing in it kept 14 points and text
                    // with one word kept 36, and the panel is sized once, before there
                    // are any words: so the first word arrived in a panel 22 points too
                    // short, which pushed the status against the top edge and cut the
                    // second line of every long sentence in half.
                    .frame(
                        maxWidth: .infinity, minHeight: IndicatorContent.wordsHeight,
                        maxHeight: IndicatorContent.wordsHeight, alignment: .topLeading)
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
        case .opening:
            LevelBars(levels: IndicatorContent.stillBars, isListening: false)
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

/// The stop symbol at the end of the line of a recording begun with the mouse. The whole
/// indicator takes the click, as it takes a drag; this is what says that it can be
/// clicked, and what a click does.
struct StopMark: View {
    var body: some View {
        Image(systemName: "stop.circle.fill")
            .font(.system(size: 18))
            .symbolRenderingMode(.hierarchical)
            .foregroundStyle(Color.primary)
    }
}

/// A few bars that move with the voice. An indicator that does not move cannot be told
/// from a broken microphone, so they also move a little with the room.
///
/// Grey and still until the microphone is listening, red from then on. The panel is on
/// screen before the microphone has opened, and whoever sees it is inclined to start
/// speaking; the colour is what says "not yet".
struct LevelBars: View {
    let levels: [Float]
    var isListening = true

    var body: some View {
        HStack(alignment: .center, spacing: 2.5) {
            ForEach(levels.indices, id: \.self) { index in
                Capsule()
                    .fill(isListening ? Color(nsColor: .systemRed) : Color.secondary.opacity(0.6))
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
/// It never takes focus; see `FloatingPanel`. It can be dragged out of the way, and what
/// is behind it shows through as much as a person has asked for. The price of the first is
/// that a click on it no longer reaches what is underneath. A click that is not a drag is
/// said through `onClick`, which ends a recording begun with the mouse.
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

    /// No shadow: the person using it took the dark line a shadow draws round a background
    /// that shows through for a black edge, and asked for it to go.
    let panel = FloatingPanel<IndicatorView>(
        takesClicks: false, isMovable: true, hasShadow: false)
    private var levels = IndicatorContent.stillBars
    private var content = IndicatorContent(glyph: .working, status: "")

    package init() {}

    /// Called when a person has dragged it somewhere and let go.
    package var onMoved: ((PanelPlace) -> Void)? {
        get { panel.onMoved }
        set { panel.onMoved = newValue }
    }

    /// Called when a person has clicked it, pressing and letting go without moving it.
    package var onClick: (() -> Void)? {
        get { panel.onClick }
        set { panel.onClick = newValue }
    }

    /// Whether a person has hold of it at this moment, which is no time to take it away.
    package var isHeld: Bool { panel.isHeld }

    /// Whether a press at this point of the screen is taken by the indicator, and so
    /// reaches nothing underneath it.
    package func takesPress(at point: NSPoint) -> Bool {
        panel.isVisible && panel.frame?.contains(point) == true
    }

    /// How it is to look and where it is to be, from now on and at once if it is showing.
    ///
    /// - Parameters:
    ///   - transparency: how much of what is behind it shows through, from 0 for none.
    ///   - place: where a person has put it, or nil for where it stands by itself.
    package func arrange(transparency: Double, place: PanelPlace?) {
        panel.transparency = transparency
        panel.place = place
        if panel.isVisible { panel.redraw(view) }
    }

    /// Shows that the key was understood and the microphone is being opened.
    ///
    /// The same size as the listening panel that follows it, so that nothing moves when
    /// the microphone answers but the bars and the line of status.
    ///
    /// - Parameters:
    ///   - message: what is being waited for, such as "麥克風啟動中…".
    ///   - previewing: whether the words will be shown as they are said.
    package func show(opening message: String, previewing: Bool = false) {
        present(
            IndicatorContent(glyph: .opening, status: message, words: previewing ? "" : nil))
    }

    /// Shows that the microphone is listening.
    ///
    /// - Parameters:
    ///   - ending: how to finish, such as "放開右 ⌘ 結束".
    ///   - previewing: whether the words will be shown as they are said.
    package func show(ending: String, previewing: Bool = false) {
        levels = IndicatorContent.stillBars
        present(
            IndicatorContent(
                glyph: .level(levels),
                status: "\(ending)・Esc 取消",
                words: previewing ? "" : nil))
    }

    /// Shows a recording begun with the mouse: the level, the line of status, and a stop
    /// symbol, because a click on it ends the recording. The other ways to end one are in
    /// the settings, where there is room to say them.
    ///
    /// - Parameters:
    ///   - status: how long it has gone, or near the end how long is left; while the
    ///     microphone opens, that it is opening.
    ///   - listening: false while the microphone opens, when the bars are grey and still.
    ///   - previewing: whether the words will be shown as they are said.
    package func show(handsFree status: String, listening: Bool, previewing: Bool = false) {
        levels = IndicatorContent.stillBars
        present(
            IndicatorContent(
                glyph: listening ? .level(levels) : .opening, status: status,
                words: previewing ? "" : nil, stops: true))
    }

    package func update(peak: Float) {
        guard case .level = content.glyph else { return }
        levels.removeFirst()
        levels.append(Self.height(ofPeak: peak))
        content.glyph = .level(levels)
        panel.redraw(view)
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
        panel.redraw(view)
    }

    /// Changes the line of status and nothing else, so the words stay where they are.
    package func setStatus(_ message: String) {
        guard panel.isVisible else {
            show(message: message)
            return
        }
        guard message != content.status else { return }
        present(content.replacingStatus(with: message))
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

    /// Takes a notice away by letting it rise as it fades. For the one that says a
    /// sentence went in.
    package func leave() {
        panel.leave()
    }

    private func present(_ next: IndicatorContent) {
        content = next
        panel.show(view, cornerRadius: next.cornerRadius)
    }

    private var view: IndicatorView {
        IndicatorView(content: content, transparency: 1 - panel.backgroundOpacity)
    }
}
