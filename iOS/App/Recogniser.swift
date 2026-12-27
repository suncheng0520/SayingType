import SayingTypePhone
import SwiftUI

/// How the model stands, as the screen says it: from what was chosen, how its files
/// stand, and what `ModelUse` holds.
enum ModelStanding: Equatable {
    /// Nobody has looked for its files yet.
    case notLooked
    /// Nothing of it is on the phone.
    case notThere
    /// Its files are being read, to see that they are the right ones.
    case checking
    /// A file is missing or cut short.
    case incomplete
    /// A file is not the file it should be.
    case wrongContents
    /// Its files are right, and the built-in recogniser is the one chosen.
    case notChosen
    case loading
    case ready
    /// Chosen and usable, and nothing has asked for it since it was let go.
    case notLoaded
    case memoryShort
    /// Left alone until the app is next on the screen. True when it would not load.
    case resting(wouldNotLoad: Bool)
    /// Left alone until the app is opened anew.
    case givenUp

    init(chosen: Recogniser, files: ModelFilesStanding, use: ModelUse) {
        switch files {
        case .notLooked: self = .notLooked
        case .nothing: self = .notThere
        case .checking: self = .checking
        case .incomplete: self = .incomplete
        case .wrongContents: self = .wrongContents
        case .whole:
            guard chosen == .model else {
                self = .notChosen
                return
            }
            switch use.standing {
            case .givenUp:
                self = .givenUp
            case .resting:
                self = .resting(wouldNotLoad: use.trouble == .wouldNotLoad)
            case .usable:
                if use.isHeld {
                    self = use.isLoaded ? .ready : .loading
                } else {
                    self = use.trouble == .memoryShort ? .memoryShort : .notLoaded
                }
            }
        }
    }
}

/// Every word the app says about the recogniser, in one place.
///
/// For a person who does not program: what happens and what they can do, and nothing of
/// how. No name of a library or of a part of the phone, no time limit, no code.
///
/// **Few words.** The person using the app said the first version had too many. How
/// the model stands is a handful of characters, the same in the row on the main screen
/// and in the sheet, and what explains a setting is behind its mark (`NoteMark`).
enum RecogniserWords {
    static let builtIn = "內建"

    /// How the model stands: the second line of the row on the main screen, and under
    /// the model's name in the sheet. Nil where there is nothing to say.
    static func state(_ standing: ModelStanding, isChosen: Bool) -> String? {
        switch standing {
        case .notLooked: nil
        case .notChosen: "已放進手機"
        case .notThere: isChosen ? "不在手機上，先用內建" : "還沒放進手機"
        case .checking: "檢查檔案中…"
        case .incomplete: "檔案不完整，要重新放"
        case .wrongContents: "檔案不對，要重新放"
        case .loading: "載入中…"
        case .ready: "已載入"
        case .notLoaded: "錄音時載入"
        case .memoryShort: "記憶體不夠，先用內建"
        case .resting(let wouldNotLoad): wouldNotLoad ? "載入失敗，先用內建" : "剛才出錯，先用內建"
        case .givenUp: "沒有回應，先用內建"
        }
    }

    /// In the sheet only, under how it stands: what a person can do about it, where
    /// there is something.
    static func whatToDo(_ standing: ModelStanding) -> String? {
        switch standing {
        case .resting: "離開 app 再回來會重試。"
        case .givenUp: "把 app 關掉重開會重試。"
        default: nil
        }
    }

    /// After a launch that found the run before had ended while loading the model: in
    /// the row on the main screen for as long as that run lasts, and in the sheet until
    /// a person chooses again.
    static let tookBack = "上次載入時 app 關掉了，先改回內建。"

    /// Why the built-in recogniser wrote a sentence though the model was chosen.
    ///
    /// - Parameters:
    ///   - files: how the model's files stood then, which is what "not on the phone"
    ///     was: nothing there, still being read, or not usable.
    ///   - wouldNotLoad: what the model is resting from is a load that failed, so that
    ///     the card says what the row does.
    static func reason(
        _ why: SentencePlan.Why, files: ModelFilesStanding, wouldNotLoad: Bool
    ) -> String {
        switch why {
        case .notChosen: ""
        case .notOnThePhone:
            switch files {
            case .checking: "還在檢查模型檔案"
            case .incomplete: "模型檔案不完整"
            case .wrongContents: "模型檔案不對"
            case .notLooked, .nothing, .whole: "模型不在手機上"
            }
        case .behindNoWindow: "app 不在畫面上"
        case .notLoaded: "模型還沒載入"
        case .memoryShort: "記憶體不夠"
        case .resting: wouldNotLoad ? "模型載入失敗" : "模型剛才出錯"
        case .stillStopping: "模型還在處理上一句"
        case .givenUp: "模型沒有回應"
        case .notLoadedInTime: "模型還在載入"
        case .wouldNotLoad: "模型載入失敗"
        case .refused: "模型出錯"
        case .late: "模型太慢"
        case .lostItsPlace: "app 離開了畫面"
        }
    }

    /// The line on a sentence's card, the same shape for every reason.
    static func writtenByBuiltIn(_ reason: String) -> String { "內建寫的：\(reason)" }

    /// Behind the model's mark: what it costs, and what it writes differently.
    static let modelNote = [
        "佔約 1 GB 空間，用的時候再佔 1 到 2 GB 記憶體，載入要幾秒。來不及或出錯時，那一句由內建寫。",
        "句尾有句號，「嗯」會寫出來，一個一個唸的數字寫成國字。",
    ]

    static let fullStop = "句尾加句號"
    static let fullStopNote = ["關掉就拿掉句尾的句號。內建本來就不加。"]

    static let delete = "刪掉模型"
    static let deleteQuestion = "刪掉模型？"
    static let deleteFailed = "沒有刪掉，請再試一次。"

    /// What deleting gives back and costs. The room is what is there, which is a
    /// gigabyte only when the whole model is.
    static func deleteDetail(bytes: Int64) -> String {
        let megabytes = Double(bytes) / 1_000_000
        let room =
            switch megabytes {
            case 950...: "約 \(Int((megabytes / 1000).rounded())) GB"
            case 1...: "約 \(Int(megabytes.rounded())) MB"
            default: "不到 1 MB"
            }
        return "會空出\(room)，要再用得重新放。"
    }
}

/// The row on the main screen: which recogniser, and how the model stands when it is the
/// one chosen. It opens the sheet.
///
/// In the run that took the choice back it says that too. The app changed what a person
/// had chosen, which is theirs to be told and not to find.
struct RecogniserRow: View {
    let model: DictationModel
    let open: () -> Void

    var body: some View {
        let isChosen = model.recogniser == .model
        let standing = ModelStanding(
            chosen: model.recogniser, files: model.modelFiles, use: model.modelUse)
        let isNews = model.modelWasTakenBack && model.modelWasTakenBackNow
        let words =
            isChosen
            ? RecogniserWords.state(standing, isChosen: true)
            : isNews ? RecogniserWords.tookBack : nil
        Button(action: open) {
            VStack(alignment: .leading, spacing: 4) {
                HStack {
                    Text("辨識")
                        .foregroundStyle(.primary)
                    Spacer(minLength: 12)
                    Text(isChosen ? PhoneModel.shownName : RecogniserWords.builtIn)
                        .foregroundStyle(.secondary)
                    Image(systemName: "chevron.right")
                        .font(.footnote.weight(.semibold))
                        .foregroundStyle(.tertiary)
                }
                if let words {
                    Text(words)
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
            }
            .padding(12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(.quaternary.opacity(0.5), in: RoundedRectangle(cornerRadius: 14))
        }
        .buttonStyle(.plain)
    }
}

/// Where the recogniser is chosen: the two there are and how the model stands, the full
/// stop, deleting the model when there is one, and the licences.
///
/// What explains a thing is closed until its mark is pressed, and closed again each
/// time the sheet opens, which makes it anew.
///
/// **Nothing here fetches the model.** In this version its files are put on the phone
/// over the cable, and until they are there and were read it cannot be chosen.
struct RecogniserSheet: View {
    let model: DictationModel
    @Environment(\.dismiss) private var dismiss
    @State private var showsNotices = Demo.screen == "notices"
    @State private var asksToDelete = Demo.screen == "delete"
    @State private var open = Note.asked.intersection([.model, .fullStop])

    var body: some View {
        NavigationStack {
            List {
                Section {
                    builtInRow
                    modelRow
                }
                Section { fullStopRow }
                if model.modelCanBeDeleted || model.deletingFailed {
                    Section { deleteRow }
                }
                Section { noticesRow }
            }
            .font(.callout)
            .navigationTitle("辨識")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) { Button("完成") { dismiss() } }
            }
            .navigationDestination(isPresented: $showsNotices) { Notices() }
            .alert(RecogniserWords.deleteQuestion, isPresented: $asksToDelete) {
                Button("刪掉", role: .destructive) { model.deleteTheModel() }
                Button("取消", role: .cancel) {}
            } message: {
                Text(RecogniserWords.deleteDetail(bytes: model.bytesDeletingGivesBack))
            }
            .onAppear { model.lookForTheModel(sheetOpened: true) }
            .task {
                // For a photograph, and to run what the buttons run: nothing presses the
                // glass of a simulator.
                guard let press = Demo.press, press == "choose" || press == "delete" else {
                    return
                }
                try? await Task.sleep(for: .seconds(1.5))
                if press == "choose" { model.choose(.model) } else { model.deleteTheModel() }
            }
        }
    }

    // MARK: The two recognisers

    private var builtInRow: some View {
        choice(.builtIn, name: RecogniserWords.builtIn)
            .listRowInsets(Self.insets)
    }

    /// The model: its name and mark, how it stands when there is something to say, and
    /// behind the mark what it costs.
    private var modelRow: some View {
        let isChosen = model.recogniser == .model
        let standing = ModelStanding(
            chosen: model.recogniser, files: model.modelFiles, use: model.modelUse)
        // Not until its files were read and found right. Chosen already, it can be
        // pressed, which changes nothing.
        let canBeChosen = model.modelIsOnThePhone || isChosen
        // Taken back, that is what there is to say of it, and that it is there is not.
        let lines = [
            model.modelWasTakenBack && standing == .notChosen
                ? nil : RecogniserWords.state(standing, isChosen: isChosen),
            RecogniserWords.whatToDo(standing),
            model.modelWasTakenBack ? RecogniserWords.tookBack : nil,
        ].compactMap { $0 }
        return VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 0) {
                choice(.model, name: PhoneModel.shownName, canBeChosen: canBeChosen, fills: false)
                // Beside the choice and not in it: it answers when the model cannot
                // be chosen, and pressing it chooses nothing.
                NoteMark(note: .model, name: PhoneModel.shownName, open: $open)
                // The rest of the row chooses, as the name does.
                Button {
                    model.choose(.model)
                } label: {
                    Color.clear
                        .frame(maxWidth: .infinity, minHeight: Self.rowHeight)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .disabled(!canBeChosen)
                .accessibilityHidden(true)
            }
            if !lines.isEmpty || open.contains(.model) {
                VStack(alignment: .leading, spacing: 8) {
                    if !lines.isEmpty {
                        VStack(alignment: .leading, spacing: 2) {
                            ForEach(lines, id: \.self) { Text($0) }
                        }
                        .font(.footnote)
                        .foregroundStyle(Color.secondary)
                    }
                    if open.contains(.model) { NoteWords(words: RecogniserWords.modelNote) }
                }
                // Under the name, which stands after the tick.
                .padding(.leading, Self.tickWidth)
                // The first line is as tall as a finger wants; the words are not that
                // far from the name.
                .padding(.top, -7)
                .padding(.bottom, 14)
                .padding(.trailing, 12)
            }
        }
        .listRowInsets(Self.insets)
    }

    private static let rowHeight: CGFloat = 44
    /// The tick and the space after it.
    private static let tickWidth: CGFloat = 28
    /// As far in as the list puts its own rows, and to the right the room is the
    /// mark's or the switch's own.
    private static let insets = EdgeInsets(top: 0, leading: 20, bottom: 0, trailing: 8)

    /// The tick and the name, as a button that chooses.
    private func choice(
        _ recogniser: Recogniser, name: String, canBeChosen: Bool = true, fills: Bool = true
    ) -> some View {
        Button {
            model.choose(recogniser)
        } label: {
            HStack(spacing: 0) {
                Image(systemName: "checkmark")
                    .font(.callout.weight(.semibold))
                    .foregroundStyle(Color.accentColor)
                    .opacity(model.recogniser == recogniser ? 1 : 0)
                    .frame(width: Self.tickWidth, alignment: .leading)
                    .accessibilityHidden(true)
                Text(name)
                    .foregroundStyle(canBeChosen ? Color.primary : Color.secondary)
            }
            .frame(
                maxWidth: fills ? .infinity : nil, minHeight: Self.rowHeight, alignment: .leading
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(!canBeChosen)
        .accessibilityAddTraits(model.recogniser == recogniser ? .isSelected : [])
    }

    // MARK: The rest

    private var fullStopRow: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 0) {
                Text(RecogniserWords.fullStop)
                    .accessibilityHidden(true)
                NoteMark(note: .fullStop, name: RecogniserWords.fullStop, open: $open)
                Spacer(minLength: 8)
                Toggle(
                    RecogniserWords.fullStop,
                    isOn: Binding(
                        get: { model.endsWithFullStop },
                        set: { model.keepFullStop($0) })
                )
                .labelsHidden()
            }
            .frame(minHeight: Self.rowHeight)
            if open.contains(.fullStop) {
                NoteWords(words: RecogniserWords.fullStopNote)
                    .padding(.top, -7)
                    .padding(.bottom, 14)
            }
        }
        .listRowInsets(EdgeInsets(top: 0, leading: 20, bottom: 0, trailing: 16))
    }

    private var deleteRow: some View {
        VStack(alignment: .leading, spacing: 4) {
            if model.modelCanBeDeleted {
                Button(RecogniserWords.delete, role: .destructive) { asksToDelete = true }
                    .disabled(model.isDeletingTheModel)
            }
            if model.deletingFailed {
                Text(RecogniserWords.deleteFailed)
                    .font(.footnote)
                    .foregroundStyle(Color.red)
            }
        }
    }

    private var noticesRow: some View {
        Button {
            showsNotices = true
        } label: {
            HStack {
                // The colour by name: in a list a button's label is drawn in the tint,
                // and "primary" there is the tint too.
                Text("授權聲明").foregroundStyle(Color.primary)
                Spacer()
                Image(systemName: "chevron.right")
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(.tertiary)
            }
        }
    }
}

/// The licences of what the app is built from and of the model, as the repository's
/// `THIRD-PARTY-NOTICES.md` has them.
private struct Notices: View {
    private let text: String? = Bundle.main
        .url(forResource: "THIRD-PARTY-NOTICES", withExtension: "md")
        .flatMap { try? String(contentsOf: $0, encoding: .utf8) }

    var body: some View {
        ScrollView {
            Text(text.map(Self.unwrapped) ?? "這個版本沒有帶授權聲明。")
                .font(.footnote)
                .textSelection(.enabled)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(16)
        }
        .navigationTitle("授權聲明")
        .navigationBarTitleDisplayMode(.inline)
    }

    /// A line this long was broken by whoever wrote the file, not ended.
    private static let wrappedLength = 60

    /// The file's paragraphs, each as one line for the phone to break where it fits.
    ///
    /// The file is kept under a hundred columns, and a phone shows about fifty: every
    /// line was broken twice, the second time in its middle. A line is joined to the
    /// one before only where both begin with a letter and the one before was long
    /// enough to have been broken. Headings, tables, lists, whatever is indented and
    /// short lines such as a copyright line stay as they are.
    ///
    /// Only where lines end may differ from the file. If anything else would, the file
    /// is shown as it is: these are other people's licences.
    static func unwrapped(_ text: String) -> String {
        var lines: [String] = []
        var lastWasWrapped = false
        for line in text.split(separator: "\n", omittingEmptySubsequences: false) {
            let isProse = line.first.map { $0.isLetter || $0 == "`" || $0 == "(" } ?? false
            if isProse, lastWasWrapped, let last = lines.popLast() {
                lines.append(last + " " + line)
            } else {
                lines.append(String(line))
            }
            lastWasWrapped = isProse && line.count >= wrappedLength
        }
        let joined = lines.joined(separator: "\n")
        let bare: (String) -> String = { String($0.filter { !$0.isWhitespace }) }
        return bare(joined) == bare(text) ? joined : text
    }
}
