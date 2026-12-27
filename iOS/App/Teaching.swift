import SayingTypeCore
import SayingTypePhone
import SwiftUI
import UIKit

/// Teaching the app a word from a sentence it wrote: "it wrote this, and I meant that".
///
/// The Mac's history window does the same, and what may be taught and what the sentence
/// would become are the core's to say (`TaughtTerms.lesson`, `Pipeline.trial`), the same
/// code on both. This is how it is asked on a phone: the wrong word is selected in the
/// sentence, since typing a word the recogniser got wrong means typing it wrong on
/// purpose, and the right one is typed.
///
/// Nothing is kept until 加入字典 is pressed, and what is kept is one line in the one
/// file of the person's dictionary folder that is the app's to write.
struct TeachSheet: View {
    let sentence: DictationModel.Sentence
    let model: DictationModel

    private enum Field { case heard, meant }

    /// What the two fields hold.
    private struct Fields: Equatable {
        var heard: String
        var meant: String
    }

    /// What trying the fields on the sentence found, kept with the fields it was found
    /// about, so that it is never shown beside others.
    private struct Verdict {
        var fields: Fields
        var trial: TaughtTerms.Trial?
    }

    /// How long the typing has to have stopped before the fields are tried. Trying runs
    /// the sentence twice and builds a resolver, on the main thread: 66 ms on a Mac for
    /// a sentence of 124 characters, and at every key that would be felt on a phone.
    private static let pause: Duration = .milliseconds(250)

    @Environment(\.dismiss) private var dismiss
    @State private var heard = Demo.heard ?? ""
    @State private var meant = Demo.meant ?? ""
    @State private var verdict: Verdict?
    @State private var failure: String?
    @State private var hasPressedForDemo = false
    @FocusState private var focus: Field?

    private var fields: Fields { Fields(heard: heard, meant: meant) }

    /// What was found about the fields as they are now. Nothing while a try is owed:
    /// what was found about text that has since changed is not said of the new text.
    private var trial: TaughtTerms.Trial? {
        guard let verdict, verdict.fields == fields else { return nil }
        return verdict.trial
    }
    /// True while a field holds sounds that no character has been chosen for. A Zhuyin
    /// keyboard writes them into the field as text, and they are not a word to keep.
    private var isChoosing: Bool {
        HalfTyped.holdsSounds(heard) || HalfTyped.holdsSounds(meant)
    }
    /// Whether the fields hold anything to try.
    private var canBeTried: Bool {
        let nothing = CharacterSet.whitespacesAndNewlines
        return !isChoosing
            && !heard.trimmingCharacters(in: nothing).isEmpty
            && !meant.trimmingCharacters(in: nothing).isEmpty
    }
    /// Whether a press has anything to ask. Not whether there is a lesson: that is
    /// found a moment after the typing stops, and a press finds it for itself.
    private var canPress: Bool {
        hasDictionary && canBeTried && !Self.isRefusal(trial)
    }
    /// False when the app has no pipeline, which its main screen says too.
    private var hasDictionary: Bool { model.pipelineFacts != nil }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    VStack(alignment: .leading, spacing: 6) {
                        Text("在句子上按住，選起寫錯的字")
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                        SelectableSentence(text: sentence.text) { heard = $0 }
                            .padding(12)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .background(
                                .quaternary.opacity(0.5), in: RoundedRectangle(cornerRadius: 12))
                    }
                    field("它寫成", prompt: "寫錯的字", text: $heard, is: .heard)
                    field("應該是", prompt: "你要的字", text: $meant, is: .meant)
                        .submitLabel(.done)
                        .onSubmit(keep)
                    Text(
                        hasDictionary
                            ? Self.words(for: trial, typed: meant, choosing: isChoosing)
                            : "字典沒有讀進來，所以現在沒辦法教。"
                    )
                    .font(.callout)
                    .foregroundStyle(Self.isRefusal(trial) || !hasDictionary ? .orange : .secondary)
                    .textSelection(.enabled)
                    .fixedSize(horizontal: false, vertical: true)
                    if let failure {
                        Text(failure)
                            .font(.callout)
                            .foregroundStyle(.red)
                    }
                }
                .padding(16)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .navigationTitle("教它一個詞")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("加入字典", action: keep)
                        .disabled(!canPress)
                }
            }
        }
        .onAppear {
            // A file put there since the last sentence is part of what is asked.
            model.lookAtOwnFiles()
            tryNow()
        }
        .onChange(of: fields) {
            failure = nil
            if Demo.pressesKeep, !hasPressedForDemo {
                hasPressedForDemo = true
                keep()
            }
        }
        // Begun again at every change of a field, the one before it cancelled, and
        // cancelled when the form goes.
        .task(id: fields) {
            // Tried already, as the form appeared or at a press.
            guard verdict?.fields != fields else { return }
            try? await Task.sleep(for: Self.pause)
            guard !Task.isCancelled else { return }
            tryNow()
        }
    }

    private func field(
        _ name: String, prompt: String, text: Binding<String>, is field: Field
    ) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(name)
                .font(.footnote)
                .foregroundStyle(.secondary)
            TextField(prompt, text: text)
                .textFieldStyle(.roundedBorder)
                .font(.title3)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .focused($focus, equals: field)
        }
    }

    /// Tries the fields as they are, and says what was found.
    @discardableResult
    private func tryNow() -> TaughtTerms.Trial? {
        let now = fields
        let found = canBeTried ? model.trial(heard: now.heard, meant: now.meant, on: sentence) : nil
        verdict = Verdict(fields: now, trial: found)
        return found
    }

    private func keep() {
        // From the fields as they are at the press: the try that waits for the typing
        // to stop may not have run, and nothing rests on it.
        guard case .ready(let lesson, _) = tryNow() else { return }
        failure = nil
        if let problem = model.keep(lesson, taughtFrom: sentence) {
            failure = problem
            return
        }
        dismiss()
    }

    static func isRefusal(_ trial: TaughtTerms.Trial?) -> Bool {
        if case .refused = trial { return true }
        return false
    }

    /// What the form says under its two fields.
    static func words(for trial: TaughtTerms.Trial?, typed: String, choosing: Bool) -> String {
        if choosing { return "欄位裡還有注音符號，字選好之後才能加入。" }
        switch trial {
        case nil:
            return "加入之後，以後每次聽到都會改。已經打出去的字不會變。"
        case .refused(let refusal):
            return refusal.wordsOnAPhone
        case .ready(let lesson, let sentence):
            var lines: [String] = []
            if lesson.meant != typed.trimmingCharacters(in: .whitespacesAndNewlines) {
                lines.append("字典裡這個詞寫作「\(lesson.meant)」，會照這個寫。")
            }
            if let sentence {
                lines.append("這一句會變成：\(sentence)")
            } else {
                lines.append("這一句裡沒有「\(lesson.heard)」，所以不會變。以後聽到才會改。")
            }
            return lines.joined(separator: "\n")
        }
    }
}

extension TaughtTerms.Refusal {
    /// Why not, for the person who asked. Nothing for the two that only mean the form is
    /// not filled in yet.
    ///
    /// The Mac's words send a person to a rule file and to the dictionary file. A phone
    /// has neither to open, so these say what can be done here.
    var wordsOnAPhone: String {
        switch self {
        case .nothingHeard, .nothingMeant: ""
        case .same: "兩邊一樣，沒有東西可以教。"
        case .tooShort:
            "只有一個字的話，每個出現的地方都會被換掉，所以不收。把旁邊的字一起選進來，教整個詞。"
        case .isATerm(let term):
            "「\(term)」是字典裡一個詞的正式寫法，不是聽錯的字，在這裡改不了它。"
        case .alreadyKnown(let term):
            "字典已經會把它寫成「\(term)」了。"
        }
    }
}

/// The sentence, where a run of it can be selected with the system's handles.
///
/// SwiftUI's own text can be copied whole on a phone and not selected in part, so this
/// is a text view that cannot be edited. Each change of the selection is reported, and
/// an empty one is not: the selection goes when another field takes the keyboard, and
/// that is not the person taking back what they chose.
private struct SelectableSentence: UIViewRepresentable {
    let text: String
    let selected: (String) -> Void

    func makeCoordinator() -> Coordinator { Coordinator(selected: selected) }

    func makeUIView(context: Context) -> UITextView {
        let view = UITextView()
        view.isEditable = false
        view.isSelectable = true
        view.isScrollEnabled = false
        view.backgroundColor = .clear
        view.textContainerInset = .zero
        view.textContainer.lineFragmentPadding = 0
        view.font = .preferredFont(forTextStyle: .title3)
        view.adjustsFontForContentSizeCategory = true
        view.textColor = .label
        view.dataDetectorTypes = []
        view.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        view.text = text
        view.delegate = context.coordinator
        if let range = Demo.selection, NSMaxRange(range) <= (text as NSString).length {
            // For a photograph, once the view is in its window.
            DispatchQueue.main.async {
                view.becomeFirstResponder()
                view.selectedRange = range
            }
        }
        return view
    }

    func updateUIView(_ view: UITextView, context: Context) {
        if view.text != text { view.text = text }
        context.coordinator.selected = selected
    }

    func sizeThatFits(_ proposal: ProposedViewSize, uiView: UITextView, context: Context)
        -> CGSize?
    {
        guard let width = proposal.width, width.isFinite, width > 0 else { return nil }
        let fitted = uiView.sizeThatFits(CGSize(width: width, height: .greatestFiniteMagnitude))
        return CGSize(width: width, height: fitted.height)
    }

    @MainActor
    final class Coordinator: NSObject, UITextViewDelegate {
        var selected: (String) -> Void

        init(selected: @escaping (String) -> Void) { self.selected = selected }

        func textViewDidChangeSelection(_ textView: UITextView) {
            let range = textView.selectedRange
            guard range.length > 0, let text = textView.text else { return }
            selected((text as NSString).substring(with: range))
        }
    }
}

/// Under the sentence a word was just taught from: that it was kept, and the sentence
/// as it is written now.
struct TaughtNote: View {
    let taught: DictationModel.Taught
    let model: DictationModel
    @State private var isCopied = false

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Label("已加入字典：\(taught.heard) → \(taught.meant)", systemImage: "checkmark.circle")
                .font(.footnote)
                .foregroundStyle(.secondary)
            if let rewritten = taught.rewritten {
                Text("這一句現在會寫成：\(rewritten)")
                    .font(.callout)
                    .textSelection(.enabled)
                    .fixedSize(horizontal: false, vertical: true)
                Button(isCopied ? "已複製" : "複製改好的", systemImage: "doc.on.doc") {
                    model.copy(rewritten: rewritten)
                    isCopied = true
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// The words taught on this phone, to be read and taken back.
///
/// A phone has no file to open, and a wrong lesson changes every sentence after it.
/// Taking one out removes that one line from the app's own file and nothing else; see
/// `TaughtTerms.remove`.
struct TaughtWords: View {
    let model: DictationModel
    @Environment(\.dismiss) private var dismiss
    @State private var failure: String?

    var body: some View {
        NavigationStack {
            List {
                if let failure {
                    Section {
                        Text(failure).foregroundStyle(.red)
                    }
                }
                if model.taught.isEmpty {
                    Section {
                        Text("還沒有教過詞。在一句話上按「教它一個詞」就能教。")
                            .foregroundStyle(.secondary)
                    }
                } else {
                    Section {
                        ForEach(model.taught) { lesson in
                            row(lesson)
                                .swipeActions(edge: .trailing, allowsFullSwipe: false) {
                                    Button("刪除", role: .destructive) {
                                        failure = model.forget(lesson)
                                    }
                                }
                        }
                    } footer: {
                        Text(
                            "往左滑可以刪掉一條，下一句就不再照它改。"
                                + "這裡列的是這支手機的 app 自己記下的詞；另外放進來的字典檔不在這裡，也不會被這裡改動。"
                        )
                    }
                }
            }
            .navigationTitle("教過的詞")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("完成") { dismiss() }
                }
            }
        }
        .onAppear { model.lookAtOwnFiles() }
    }

    @ViewBuilder private func row(_ lesson: TaughtTerms.Kept) -> some View {
        if let heard = lesson.heard {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(heard)
                Image(systemName: "arrow.right")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                Text(lesson.meant)
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("寫成\(heard)的，改成\(lesson.meant)")
        } else {
            Text("「\(lesson.meant)」照這個寫法")
        }
    }
}
