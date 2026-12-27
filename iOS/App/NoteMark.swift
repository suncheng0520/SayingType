import SwiftUI

/// An explanation that is closed until its mark is pressed.
///
/// The person using the app said the screens had too many words on them and asked for
/// what the Mac's settings have: a small mark after a setting's name, and the words
/// under the setting only when the mark is pressed.
///
/// **What is true now, and what a person has to do something about, is never one of
/// these.** How the model stands, a file that cannot be used and anything in red are
/// said whether or not anybody asks.
enum Note: String, Hashable {
    /// What the model costs and what it writes differently.
    case model
    case fullStop
    case standby

    /// The ones a photograph asked to have open, with commas between.
    static var asked: Set<Note> {
        Set((Demo.note ?? "").split(separator: ",").compactMap { Note(rawValue: String($0)) })
    }
}

/// The mark after a setting's name. It opens the explanation under the setting, and
/// closes it.
///
/// **A button of its own.** It is never inside the thing it explains, so pressing it
/// chooses nothing and switches nothing, and it answers when that thing cannot be
/// pressed, which is when an explanation is wanted. It is as large to the finger as
/// any button, 44 points, though the picture is small. Every mark looks the same, so
/// each is named for its setting.
///
/// Which are open is the screen's to keep, and is saved nowhere: a sheet has them all
/// closed each time it opens.
struct NoteMark: View {
    let note: Note
    /// The setting's name, as its row says it.
    let name: String
    @Binding var open: Set<Note>
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let isOpen = open.contains(note)
        Button {
            // The explanation grows out under the row. With Reduce Motion it is there.
            withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.18)) {
                if isOpen { open.remove(note) } else { open.insert(note) }
            }
        } label: {
            Image(systemName: isOpen ? "info.circle.fill" : "info.circle")
                .font(.body)
                .foregroundStyle(isOpen ? Color.accentColor : Color.secondary)
                // The picture close to the name, and the rest of the room to its right.
                .padding(.leading, 6)
                .frame(width: 44, height: 44, alignment: .leading)
                .contentShape(Rectangle())
        }
        // In a list, a row with more than one button gives each its own press only
        // when none of them has the list's own style.
        .buttonStyle(.borderless)
        .accessibilityLabel("說明，\(name)")
        .accessibilityValue(isOpen ? "已展開" : "已收合")
    }
}

/// The words of an explanation, under its setting.
struct NoteWords: View {
    let words: [String]

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            ForEach(words, id: \.self) { Text($0) }
        }
        .font(.footnote)
        .foregroundStyle(Color.secondary)
        .fixedSize(horizontal: false, vertical: true)
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}
