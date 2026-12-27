import SayingTypePhone
import SwiftUI

/// How the model stands, as the screen says it: one of eight things, from what was
/// chosen, whether its files are there, and what `ModelUse` holds.
enum ModelStanding: Equatable {
    /// Its files are not on the phone.
    case notThere
    /// They are, and the built-in recogniser is the one chosen.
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

    init(chosen: Recogniser, isOnThePhone: Bool, use: ModelUse) {
        guard isOnThePhone else {
            self = .notThere
            return
        }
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

/// Every word the app says about the recogniser, in one place.
///
/// For a person who does not program: what happens and what they can do, and nothing of
/// how. No name of a library or of a part of the phone, no time limit, no code.
enum RecogniserWords {
    static let builtIn = "內建"
    static let builtInDetail = "手機自己的語音辨識，不用另外放模型。"

    /// The second line of the row on the main screen, when the model is the one chosen.
    static func short(_ standing: ModelStanding) -> String? {
        switch standing {
        case .notChosen: nil
        case .notThere: "模型不在手機上，先由內建來寫"
        case .loading: "載入中…"
        case .ready: "已載入"
        case .notLoaded: "還沒載入，錄音時會載入"
        case .memoryShort: "記憶體不夠，先由內建來寫"
        case .resting: "剛才出了狀況，先由內建來寫"
        case .givenUp: "沒有回應，先由內建來寫"
        }
    }

    /// Under the model's name in the sheet.
    static func long(_ standing: ModelStanding, isChosen: Bool) -> String {
        switch standing {
        case .notThere:
            isChosen
                ? "模型不在這支手機上了，句子先由內建來寫。"
                : "模型還沒放進這支手機，現在不能選。"
        case .notChosen: "模型已經在手機上，可以選。"
        case .loading: "載入中，要幾秒。這時候說的句子可能由內建來寫。"
        case .ready: "已載入，可以用。"
        case .notLoaded: "還沒載入，開始錄音時會載入。"
        case .memoryShort: "手機現在留給 app 的記憶體不夠，沒有載入。句子先由內建來寫。"
        case .resting(let wouldNotLoad):
            (wouldNotLoad ? "載入失敗。" : "剛才沒能寫出句子，先停用。")
                + "離開 app 再回來會再試一次，這段時間由內建來寫。"
        case .givenUp:
            "模型沒有回應，這次不再用，句子由內建來寫。把 SayingType 整個關掉再打開，才會再試。"
        }
    }

    /// Why the built-in recogniser wrote a sentence though the model was chosen.
    static func reason(_ why: SentencePlan.Why) -> String {
        switch why {
        case .notChosen: ""
        case .notOnThePhone: "模型不在這支手機上"
        case .behindNoWindow: "app 不在畫面上，也沒有開鍵盤待命"
        case .notLoaded: "模型還沒載入"
        case .memoryShort: "手機留給 app 的記憶體不夠"
        case .resting: "模型剛才出了狀況，先停用"
        case .stillStopping: "模型還在處理上一句"
        case .givenUp: "模型沒有回應，這次不再用"
        case .notLoadedInTime: "模型還在載入"
        case .wouldNotLoad: "模型載入失敗"
        case .refused: "模型沒能寫出這一句"
        case .late: "模型太慢了"
        case .lostItsPlace: "app 離開了畫面"
        }
    }

    /// The line on a sentence's card.
    static func writtenByBuiltIn(_ why: SentencePlan.Why) -> String {
        "這一句是內建寫的：\(reason(why))。"
    }

    static let costs = [
        "模型約佔手機 1 GB 空間，載入後再多用約 1 GB 記憶體。",
        "打開 app 或鍵盤待命時載入，要幾秒。",
        "它還沒載好、太慢或出錯時，那一句由內建寫出來，不會丟。",
    ]

    static let differences = [
        "每句句尾有句號。",
        "停頓時的「嗯」會寫出來。",
        "一個一個唸的數字寫成國字，像「二零二六」。",
    ]

    static let fullStop = "句尾加句號"
    static let fullStopDetail = "關掉後，句尾的句號會拿掉。內建本來就不加句號，開著也不會替它加。"
}

/// The row on the main screen: which recogniser, and how the model stands when it is the
/// one chosen. It opens the sheet.
struct RecogniserRow: View {
    let model: DictationModel
    let open: () -> Void

    var body: some View {
        let standing = ModelStanding(
            chosen: model.recogniser, isOnThePhone: model.modelIsOnThePhone, use: model.modelUse)
        let name = model.recogniser == .model ? PhoneModel.shownName : RecogniserWords.builtIn
        Button(action: open) {
            VStack(alignment: .leading, spacing: 4) {
                HStack {
                    Text("辨識")
                        .foregroundStyle(.primary)
                    Spacer(minLength: 12)
                    Text(name)
                        .foregroundStyle(.secondary)
                    Image(systemName: "chevron.right")
                        .font(.footnote.weight(.semibold))
                        .foregroundStyle(.tertiary)
                }
                if model.recogniser == .model, let words = RecogniserWords.short(standing) {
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

/// Where the recogniser is chosen: the two there are, how the model stands, what it
/// costs, what reads differently, the full stop, and the licences.
///
/// **Nothing here fetches the model.** In this version its files are put on the phone
/// over the cable, and until they are there it cannot be chosen.
struct RecogniserSheet: View {
    let model: DictationModel
    @Environment(\.dismiss) private var dismiss
    @State private var showsNotices = Demo.screen == "notices"

    var body: some View {
        let standing = ModelStanding(
            chosen: model.recogniser, isOnThePhone: model.modelIsOnThePhone, use: model.modelUse)
        NavigationStack {
            List {
                Section("用哪一個辨識") {
                    choice(
                        .builtIn, name: RecogniserWords.builtIn,
                        detail: RecogniserWords.builtInDetail)
                    choice(
                        .model, name: PhoneModel.shownName,
                        detail: RecogniserWords.long(
                            standing, isChosen: model.recogniser == .model),
                        // Not while its files are not on the phone.
                        canBeChosen: model.modelIsOnThePhone || model.recogniser == .model)
                }
                Section("選 0.6B 之前要知道") {
                    ForEach(RecogniserWords.costs, id: \.self) { Text($0) }
                }
                Section("0.6B 寫出來不一樣的地方") {
                    ForEach(RecogniserWords.differences, id: \.self) { Text($0) }
                }
                Section {
                    Toggle(
                        RecogniserWords.fullStop,
                        isOn: Binding(
                            get: { model.endsWithFullStop },
                            set: { model.keepFullStop($0) }))
                } footer: {
                    Text(RecogniserWords.fullStopDetail)
                }
                Section {
                    Button {
                        showsNotices = true
                    } label: {
                        HStack {
                            Text("授權聲明").foregroundStyle(Color.primary)
                            Spacer()
                            Image(systemName: "chevron.right")
                                .font(.footnote.weight(.semibold))
                                .foregroundStyle(.tertiary)
                        }
                    }
                }
            }
            .font(.callout)
            .navigationTitle("辨識")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) { Button("完成") { dismiss() } }
            }
            .navigationDestination(isPresented: $showsNotices) { Notices() }
            .onAppear { model.lookForTheModel(sheetOpened: true) }
        }
    }

    private func choice(
        _ recogniser: Recogniser, name: String, detail: String, canBeChosen: Bool = true
    ) -> some View {
        Button {
            model.choose(recogniser)
        } label: {
            HStack(alignment: .firstTextBaseline, spacing: 10) {
                Image(systemName: "checkmark")
                    .font(.callout.weight(.semibold))
                    .foregroundStyle(Color.accentColor)
                    .opacity(model.recogniser == recogniser ? 1 : 0)
                    .accessibilityHidden(true)
                // The colours by name: in a list a button's label is drawn in the
                // tint, and "primary" there is the tint too.
                VStack(alignment: .leading, spacing: 3) {
                    Text(name)
                        .foregroundStyle(canBeChosen ? Color.primary : Color.secondary)
                    Text(detail)
                        .font(.footnote)
                        .foregroundStyle(Color.secondary)
                }
            }
        }
        .disabled(!canBeChosen)
        .accessibilityAddTraits(model.recogniser == recogniser ? .isSelected : [])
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
