import AppKit
import SayingTypeCore
import SwiftUI

/// What the history window shows and what it may ask for.
///
/// The controller fills it in and keeps it current, so the window follows a sentence
/// dictated into another application while it is open.
@MainActor @Observable
package final class HistoryModel {

    /// What trying a lesson on a sentence found.
    package enum Trial: Equatable {
        case refused(TaughtTerms.Refusal)
        /// The lesson as it would be kept, and the sentence as it would then be written
        /// when that is not how it is written now.
        case ready(TaughtTerms.Lesson, sentence: String?)
        /// The dictionary could not be asked. The words are for the person.
        case unavailable(String)
    }

    package var entries: [DictationHistory.Entry] = []
    /// False in the mode that writes what the engine wrote, where a taught word waits.
    package var dictionaryIsInUse = true

    package var copy: (String) -> Void = { _ in }
    package var clear: () -> Void = {}
    package var tryLesson:
        (_ heard: String, _ meant: String, _ sentence: DictationHistory.Entry) -> Trial = {
            _, _, _ in .unavailable("")
        }
    /// Keeps a lesson, and says what went wrong if something did.
    package var keep: (TaughtTerms.Lesson) -> String? = { _ in nil }
    package var revealTaughtWords: () -> Void = {}

    package init() {}

    /// The last thing tried, so that drawing a row again does not try it again: a trial
    /// runs the sentence through the pipeline twice.
    @ObservationIgnored private var last: (heard: String, meant: String, id: Int, found: Trial)?

    func trial(heard: String, meant: String, on entry: DictationHistory.Entry) -> Trial {
        if let last, last.heard == heard, last.meant == meant, last.id == entry.id {
            return last.found
        }
        let found = tryLesson(heard, meant, entry)
        last = (heard, meant, entry.id, found)
        return found
    }

    /// Forgets what was tried, which a lesson that was kept has made out of date.
    func forgetTrial() { last = nil }
}

extension TaughtTerms.Refusal {
    /// Why not, for the person who asked. Nothing for the two that only mean the form is
    /// not filled in yet.
    var words: String {
        switch self {
        case .nothingHeard, .nothingMeant: ""
        case .same: "兩邊一樣，沒有東西可以教。"
        case .tooShort:
            "只有一個字的話，每個出現的地方都會被換掉。要看前後文才知道對錯的，請寫成個人規則。"
        case .isATerm(let term):
            "「\(term)」是字典裡一個詞的正式寫法，不是聽錯的字。要換寫法，請改字典檔裡的那一條。"
        case .alreadyKnown(let term):
            "字典已經會把它寫成「\(term)」了。"
        }
    }
}

/// What the window says about one sentence.
struct HistoryRowContent: Equatable {

    struct Line: Equatable, Identifiable {
        var id: Int
        var original: String
        var written: String
        var tag: String
        /// The category or the rule, for whoever wants to find it in a file.
        var source: String
    }

    var id: Int
    var time: String
    var text: String
    var reachedCursor: Bool
    /// What the dictionary and the rules decided, in the order it stands in the sentence.
    var changes: [Line]
    /// What was thought of and not done.
    var suggestions: [Line]
    /// The edits made the same way in every sentence, counted. Empty when there were none.
    var routine: String
    /// What the engine wrote, when that is not what was typed.
    var heard: String?

    init(_ entry: DictationHistory.Entry, clock: DateFormatter) {
        id = entry.id
        time = clock.string(from: entry.date)
        text = entry.text
        reachedCursor = entry.reachedCursor

        let summary = entry.result.map(ChangeSummary.init) ?? ChangeSummary(AnnotatedText(raw: ""))
        changes = summary.changes.enumerated().map { Self.line($0.offset, $0.element) }
        suggestions = summary.suggestions.enumerated().map { Self.line($0.offset, $0.element) }

        let names: [(ChangeSummary.Routine, String)] = [
            (.script, "簡體轉繁體"), (.punctuation, "標點"), (.spacing, "空格"),
        ]
        routine =
            names
            .compactMap { kind, name in summary.routine[kind].map { "\(name) \($0) 處" } }
            .joined(separator: "・")

        let recognised = entry.recognised.trimmingCharacters(in: .whitespacesAndNewlines)
        heard = recognised.isEmpty || recognised == entry.text ? nil : recognised
    }

    private static func line(_ position: Int, _ change: ChangeSummary.Change) -> Line {
        let tag =
            switch change.layer {
            case .dictionary: change.bySound ? "字典・音近" : "字典"
            case .rule: "規則"
            case .llm: "潤飾"
            case .script, .asr: ""
            }
        return Line(
            id: position, original: change.original, written: change.written, tag: tag,
            source: change.source ?? "")
    }
}

/// The history window's contents: every sentence of this session, what was done to each,
/// and a way to say "that word is wrong, write this from now on".
package struct HistoryView: View {
    static let width: CGFloat = 580

    let model: HistoryModel
    /// Rows drawn with their form open or their lesson kept, for looking at them in a
    /// test. Nothing in the running app passes these.
    var opened: [Int: HistoryRow.Opened] = [:]

    private static let clock: DateFormatter = {
        let clock = DateFormatter()
        clock.dateFormat = "HH:mm"
        return clock
    }()

    package init(model: HistoryModel) {
        self.model = model
    }

    package var body: some View {
        VStack(spacing: 0) {
            Text("這次開啟 SayingType 以來說過的話，最新的在最上面。只放在記憶體裡，結束程式就沒有了。")
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 16)
                .padding(.vertical, 10)
            Divider()
            if model.entries.isEmpty {
                VStack(spacing: 6) {
                    Text("還沒有聽寫過")
                        .font(.system(size: 14, weight: .medium))
                    Text("說過的每一句都會列在這裡，連同字典和規則改了什麼。")
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollView {
                    VStack(alignment: .leading, spacing: 0) {
                        ForEach(model.entries) { entry in
                            HistoryRow(
                                content: HistoryRowContent(entry, clock: Self.clock),
                                entry: entry, model: model, opened: opened[entry.id])
                            Divider()
                        }
                    }
                }
            }
            Divider()
            HStack(spacing: 8) {
                Text("教過的詞存在你的個人字典裡。")
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                Button("在 Finder 中顯示", action: model.revealTaughtWords)
                Spacer(minLength: 8)
                Button("清除歷史記錄", action: model.clear)
                    .disabled(model.entries.isEmpty)
            }
            .controlSize(.small)
            .padding(.horizontal, 16)
            .padding(.vertical, 10)
        }
        .frame(minWidth: 520, idealWidth: Self.width, minHeight: 320, idealHeight: 620)
    }
}

/// One sentence in the history window.
struct HistoryRow: View {

    /// A lesson that was kept, and the sentence as it is written now, if that changed.
    struct Kept: Equatable {
        var lesson: TaughtTerms.Lesson
        var sentence: String?
    }

    /// How a row starts out when it is not simply closed.
    struct Opened {
        var heard = ""
        var meant = ""
        var kept: Kept?
    }

    let content: HistoryRowContent
    let entry: DictationHistory.Entry
    let model: HistoryModel

    @State private var copied = false
    @State private var copiedAgain = false
    @State private var showsHeard = false
    @State private var isTeaching: Bool
    @State private var heard: String
    @State private var meant: String
    @State private var kept: Kept?
    @State private var failure: String?

    init(
        content: HistoryRowContent, entry: DictationHistory.Entry, model: HistoryModel,
        opened: Opened? = nil
    ) {
        self.content = content
        self.entry = entry
        self.model = model
        _isTeaching = State(initialValue: opened != nil && opened?.kept == nil)
        _heard = State(initialValue: opened?.heard ?? "")
        _meant = State(initialValue: opened?.meant ?? "")
        _kept = State(initialValue: opened?.kept)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                Text(content.time)
                    .font(.system(size: 11).monospacedDigit())
                    .foregroundStyle(.secondary)
                if !content.reachedCursor {
                    Label("當時沒有打進去，放在剪貼簿", systemImage: "exclamationmark.triangle.fill")
                        .font(.system(size: 11))
                        .foregroundStyle(Color(nsColor: .systemOrange))
                }
                Spacer(minLength: 8)
                Button(copied ? "已複製" : "複製") {
                    model.copy(content.text)
                    copied = true
                }
                Button(isTeaching ? "不教了" : "教它一個詞…") {
                    isTeaching.toggle()
                    failure = nil
                }
            }
            .controlSize(.small)

            Text(content.text)
                .font(.system(size: 14))
                .textSelection(.enabled)
                .fixedSize(horizontal: false, vertical: true)

            ForEach(content.changes) { line in
                change(line)
            }
            ForEach(content.suggestions) { line in
                HStack(spacing: 6) {
                    Text("沒有改，只是猜")
                        .foregroundStyle(.tertiary)
                    change(line)
                    // Once taken, the guess is a lesson, and the note below says so.
                    if kept?.lesson.heard != line.original {
                        Button("以後都這樣改") { accept(line) }
                            .controlSize(.small)
                    }
                }
                .font(.system(size: 12))
            }
            if !content.routine.isEmpty || content.heard != nil {
                HStack(spacing: 10) {
                    if !content.routine.isEmpty {
                        Text(content.routine)
                            .foregroundStyle(.tertiary)
                    }
                    if content.heard != nil {
                        Button(showsHeard ? "收起原文" : "看引擎寫的原文") { showsHeard.toggle() }
                            .buttonStyle(.link)
                    }
                }
                .font(.system(size: 11))
            }
            if showsHeard, let heard = content.heard {
                Text(heard)
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
                    .textSelection(.enabled)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if isTeaching { form }
            if let kept { note(for: kept) }
            if let failure, !failure.isEmpty {
                Text(failure)
                    .font(.system(size: 12))
                    .foregroundStyle(Color(nsColor: .systemOrange))
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func change(_ line: HistoryRowContent.Line) -> some View {
        HStack(spacing: 6) {
            Text(line.original.isEmpty ? "（加上）" : line.original)
                .foregroundStyle(.secondary)
            Image(systemName: "arrow.right")
                .font(.system(size: 9, weight: .semibold))
                .foregroundStyle(.tertiary)
            // Something a rule took out has nothing to show for itself but the saying so.
            if line.written.isEmpty {
                Text("（去掉）").foregroundStyle(.secondary)
            } else {
                Text(line.written)
            }
            if !line.tag.isEmpty {
                Text(line.tag)
                    .font(.system(size: 10))
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 5)
                    .padding(.vertical, 1)
                    .background(Capsule().fill(.quaternary))
                    .help(line.source)
            }
        }
        .font(.system(size: 12))
    }

    // MARK: - Teaching

    private var trial: HistoryModel.Trial? {
        let nothing = CharacterSet.whitespacesAndNewlines
        guard !heard.trimmingCharacters(in: nothing).isEmpty,
            !meant.trimmingCharacters(in: nothing).isEmpty
        else { return nil }
        return model.trial(heard: heard, meant: meant, on: entry)
    }

    private var form: some View {
        let trial = self.trial
        var lesson: TaughtTerms.Lesson?
        if case .ready(let ready, _) = trial { lesson = ready }

        return VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                Text("它寫成")
                TextField("寫錯的字", text: $heard)
                    .textFieldStyle(.roundedBorder)
                    .frame(width: 150)
                Text("應該是")
                TextField("你要的字", text: $meant)
                    .textFieldStyle(.roundedBorder)
                    .frame(width: 150)
                    .onSubmit { if let lesson { keep(lesson) } }
                Button("加入字典") { if let lesson { keep(lesson) } }
                    .disabled(lesson == nil)
            }
            .font(.system(size: 12))
            .controlSize(.small)

            Text(Self.words(for: trial, typed: meant, dictionaryIsInUse: model.dictionaryIsInUse))
                .font(.system(size: 11))
                .foregroundStyle(Self.isRefusal(trial) ? Color(nsColor: .systemOrange) : .secondary)
                .textSelection(.enabled)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 8).fill(.quaternary.opacity(0.5)))
    }

    static func isRefusal(_ trial: HistoryModel.Trial?) -> Bool {
        switch trial {
        case .refused, .unavailable: true
        case .ready, nil: false
        }
    }

    /// What the form says under its two fields.
    static func words(
        for trial: HistoryModel.Trial?, typed: String, dictionaryIsInUse: Bool
    ) -> String {
        switch trial {
        case nil:
            return "從上面那句話把寫錯的字複製過來最快。加入之後，以後每次聽到都會改。"
        case .refused(let refusal):
            return refusal.words
        case .unavailable(let why):
            return why
        case .ready(let lesson, let sentence):
            var lines: [String] = []
            if lesson.meant != typed.trimmingCharacters(in: .whitespacesAndNewlines) {
                lines.append("字典裡這個詞寫作「\(lesson.meant)」，會照這個寫。")
            }
            if !dictionaryIsInUse {
                lines.append("現在是不套用字典的模式，要切回「校正」才會生效。")
            } else if let sentence {
                lines.append("這一句會變成：\(sentence)")
            } else {
                lines.append("這一句裡沒有「\(lesson.heard)」，所以不會變。以後聽到才會改。")
            }
            return lines.joined(separator: "\n")
        }
    }

    private func keep(_ lesson: TaughtTerms.Lesson) {
        var sentence: String?
        if case .ready(_, let after) = model.trial(heard: heard, meant: meant, on: entry) {
            sentence = after
        }
        if let problem = model.keep(lesson) {
            failure = problem
            return
        }
        model.forgetTrial()
        failure = nil
        kept = Kept(lesson: lesson, sentence: sentence)
        isTeaching = false
        heard = ""
        meant = ""
        copiedAgain = false
    }

    /// Takes a guess the system made and did not act on, as a lesson.
    private func accept(_ line: HistoryRowContent.Line) {
        switch model.tryLesson(line.original, line.written, entry) {
        case .ready(let lesson, let sentence):
            if let problem = model.keep(lesson) {
                failure = problem
                return
            }
            model.forgetTrial()
            failure = nil
            kept = Kept(lesson: lesson, sentence: sentence)
        case .refused(let refusal):
            failure = refusal.words
        case .unavailable(let why):
            failure = why
        }
    }

    private func note(for kept: Kept) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Label(
                "已加入字典：\(kept.lesson.heard) → \(kept.lesson.meant)。下一句開始生效。",
                systemImage: "checkmark.circle.fill"
            )
            .foregroundStyle(Color(nsColor: .systemGreen))
            if let sentence = kept.sentence {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text("改好的句子：\(sentence)")
                        .foregroundStyle(.secondary)
                        .textSelection(.enabled)
                        .fixedSize(horizontal: false, vertical: true)
                    Button(copiedAgain ? "已複製" : "複製這句") {
                        model.copy(sentence)
                        copiedAgain = true
                    }
                    .controlSize(.small)
                }
            }
        }
        .font(.system(size: 12))
    }
}

/// The history window: an ordinary window that takes focus, because somebody asked for it
/// and means to type in it.
@MainActor
package final class HistoryWindow {
    private let model: HistoryModel
    private(set) var window: NSWindow?

    package init(model: HistoryModel) {
        self.model = model
    }

    /// Opens the window, or brings it back.
    ///
    /// - Parameter takingTheKeyboard: false only where a test wants to look at the real
    ///   window without taking the keyboard from the person at the machine.
    package func show(takingTheKeyboard: Bool = true) {
        if window == nil {
            let controller = NSHostingController(rootView: HistoryView(model: model))
            let window = NSWindow(contentViewController: controller)
            window.title = "歷史記錄"
            window.styleMask = [.titled, .closable, .resizable, .miniaturizable]
            window.isReleasedWhenClosed = false
            window.setContentSize(NSSize(width: HistoryView.width, height: 620))
            window.contentMinSize = NSSize(width: 520, height: 320)
            window.center()
            self.window = window
        }
        guard takingTheKeyboard else {
            window?.orderFrontRegardless()
            return
        }
        // The app has no Dock icon and is never in front of its own accord, so it has to
        // ask, or the window opens behind whatever the person is looking at.
        NSApp.activate(ignoringOtherApps: true)
        window?.makeKeyAndOrderFront(nil)
    }

    package func close() {
        window?.orderOut(nil)
    }

    package var isVisible: Bool { window?.isVisible ?? false }
}
