import SayingTypePhone
import SwiftUI

/// The app's one screen: the switch for standing by, what was said, newest first, and
/// the button that listens.
///
/// A sentence can be copied, and a word in it taught: the newest from its card, an
/// earlier one from a long press, since a tap on it copies. `Teaching.swift` has the
/// form and the list of what was taught.
///
/// Above the test facts, a row says which recogniser writes the sentences and opens the
/// sheet where that is chosen; `Recogniser.swift`.
///
/// **While a recording that came by a trip is in front, the list and the round button
/// give way to `TripControls`**: the person is on their way back to the app they were
/// typing in, and nothing here may look like the way to finish the sentence. The first
/// trial of a trip had such a button, and what was said went to this app's list and
/// not to the field (`docs/backlog.md`, P3).
struct DictationScreen: View {
    let model: DictationModel
    @State private var showsKeyboardSteps = Demo.screen == "keyboard" || Demo.screen == "typing"
    @State private var showsTaughtWords = Demo.screen == "taught" || Demo.screen == "forgot"
    @State private var showsRecogniser = ["recogniser", "notices", "delete"]
        .contains(Demo.screen ?? "")
    /// The sentence a word is being taught from.
    @State private var teaching: DictationModel.Sentence?
    @State private var hasShownDemo = false

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                // Not in what scrolls: the window grows out of the card in it, and the
                // system puts no window up for a picture that is not on the screen.
                StandingByControl(model: model)
                    .padding(.horizontal, 16)
                    .padding(.top, 12)
                    .padding(.bottom, 4)
                if let trip = model.tripOnScreen {
                    TripControls(model: model, trip: trip)
                } else {
                    ScrollView {
                        VStack(alignment: .leading, spacing: 16) {
                            warnings
                            if let newest = model.sentences.first {
                                NewestSentence(sentence: newest, model: model) {
                                    teaching = newest
                                }
                                earlier
                            } else {
                                welcome
                            }
                            RecogniserRow(model: model) { showsRecogniser = true }
                            TestFacts(model: model)
                        }
                        .padding(16)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    Divider()
                    ListeningControls(model: model)
                }
            }
            .navigationTitle("SayingType")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItemGroup(placement: .topBarTrailing) {
                    Button("教過的詞", systemImage: "character.book.closed") {
                        showsTaughtWords = true
                    }
                    Button("鍵盤", systemImage: "keyboard") { showsKeyboardSteps = true }
                }
                if !model.sentences.isEmpty {
                    ToolbarItem(placement: .topBarLeading) {
                        Button("清除") { model.clear() }
                    }
                }
            }
            .sheet(isPresented: $showsKeyboardSteps) { KeyboardSteps() }
            .sheet(isPresented: $showsTaughtWords) { TaughtWords(model: model) }
            .sheet(isPresented: $showsRecogniser) { RecogniserSheet(model: model) }
            .sheet(item: $teaching) { TeachSheet(sentence: $0, model: model) }
            .onChange(of: model.tripOnScreen != nil) { _, isOnATrip in
                // Whatever was open when the app was left is not what a trip comes to:
                // the window grows out of the card on this screen.
                guard isOnATrip else { return }
                showsKeyboardSteps = false
                showsTaughtWords = false
                showsRecogniser = false
                teaching = nil
            }
            .onChange(of: model.sentences.first?.id, initial: true) {
                // For a photograph of the form, which has to have a sentence to open on.
                guard Demo.screen == "teach", !hasShownDemo, let newest = model.sentences.first
                else { return }
                hasShownDemo = true
                teaching = newest
            }
        }
    }

    @ViewBuilder private var warnings: some View {
        switch model.engineStatus {
        case .preparing:
            Label("語音辨識準備中…", systemImage: "hourglass")
                .font(.callout)
                .foregroundStyle(.secondary)
        case .unavailable(let reason):
            Notice(text: "語音辨識不能用：\(reason)")
        case .ready:
            EmptyView()
        }
        if let problem = model.pipelineProblem {
            Notice(text: problem)
        }
    }

    private var welcome: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("點下面的按鈕開始說話，說完再點一下。")
                .font(.title3)
            Text("聲音和文字都留在這支手機上。")
                .font(.callout)
                .foregroundStyle(.secondary)
        }
        .padding(.vertical, 24)
    }

    @ViewBuilder private var earlier: some View {
        let rest = model.sentences.dropFirst()
        if !rest.isEmpty {
            VStack(alignment: .leading, spacing: 0) {
                Text("先前的句子")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .padding(.bottom, 6)
                ForEach(rest) { sentence in
                    Button {
                        model.copy(sentence)
                    } label: {
                        HStack(alignment: .firstTextBaseline) {
                            Text(sentence.text)
                                .multilineTextAlignment(.leading)
                                .foregroundStyle(.primary)
                            Spacer(minLength: 12)
                            Image(systemName: "doc.on.doc")
                                .foregroundStyle(.secondary)
                        }
                        .padding(.vertical, 10)
                    }
                    .contextMenu {
                        Button("複製", systemImage: "doc.on.doc") { model.copy(sentence) }
                        Button("教它一個詞", systemImage: "character.book.closed") {
                            teaching = sentence
                        }
                    }
                    if let taught = model.lastTaught, taught.sentence == sentence.id {
                        TaughtNote(taught: taught, model: model)
                            .padding(.bottom, 10)
                    }
                    Divider()
                }
            }
        }
    }
}

/// The sentence just said, large, with what can be done with it.
private struct NewestSentence: View {
    let sentence: DictationModel.Sentence
    let model: DictationModel
    let teach: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(sentence.text)
                .font(.title3)
                .textSelection(.enabled)
                .frame(maxWidth: .infinity, alignment: .leading)
            if let heard = sentence.heard {
                Text("聽到的是：\(heard)")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .textSelection(.enabled)
            }
            if let reason = sentence.builtInBecause {
                // The model was chosen and the built-in recogniser wrote this one.
                Text(RecogniserWords.writtenByBuiltIn(reason))
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
            HStack(spacing: 10) {
                Button("複製", systemImage: "doc.on.doc") { model.copy(sentence) }
                    .buttonStyle(.borderedProminent)
                Button("教它一個詞", systemImage: "character.book.closed", action: teach)
                    .buttonStyle(.bordered)
            }
            if let note = model.note {
                Text(note)
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
            if let taught = model.lastTaught, taught.sentence == sentence.id {
                TaughtNote(taught: taught, model: model)
            }
        }
        .padding(16)
        .background(.quaternary.opacity(0.5), in: RoundedRectangle(cornerRadius: 14))
    }
}

/// The switch that puts the small window up, and behind its mark what that does.
///
/// A switch and not something that happens by itself: the window is the system's and
/// stays on the screen in every app, and Apple's rule for it is that it goes up at a
/// person's tap and never otherwise.
///
/// The small picture of the window is always there, whether or not the explanation is
/// open: the window grows out of it.
private struct StandingByControl: View {
    let model: DictationModel
    @State private var open = Note.asked.intersection([.standby])
    @Environment(\.scenePhase) private var scenePhase

    private static let name = "鍵盤待命"

    var body: some View {
        let standby = model.standby
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 0) {
                Text(Self.name)
                    .font(.headline)
                    .accessibilityHidden(true)
                // Beside the switch and not in it: pressing it switches nothing.
                NoteMark(note: .standby, name: Self.name, open: $open)
                Spacer(minLength: 8)
                Toggle(
                    Self.name,
                    isOn: Binding(
                        get: { standby.isUp },
                        set: { $0 ? model.standBy() : model.endStandingBy() })
                )
                .labelsHidden()
                .disabled(!standby.isSupported)
            }
            HStack(alignment: .top, spacing: 12) {
                if standby.isSupported {
                    // The window as it will look, and what it grows out of.
                    StandbyCard(standby: standby)
                        .frame(width: 112, height: 42)
                        .clipShape(RoundedRectangle(cornerRadius: 8))
                        .accessibilityHidden(true)
                }
                if open.contains(.standby) {
                    Text(Self.words)
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            if let problem = standby.problem {
                Text(problem)
                    .font(.footnote)
                    .foregroundStyle(.red)
            }
        }
        .padding(.horizontal, 12)
        .padding(.top, 4)
        .padding(.bottom, 12)
        .background(.quaternary.opacity(0.5), in: RoundedRectangle(cornerRadius: 14))
        // Closed again whenever the app has been away, as a sheet is when it opens.
        .onChange(of: scenePhase) { _, phase in
            if phase == .background { open.removeAll() }
        }
    }

    private static let minutes = Int(StandingBy.longestIdle / 60)
    private static let words =
        "打開後，在別的 app 裡按鍵盤的麥克風鍵就直接錄，不用先跳到這裡。"
        + "小視窗 \(minutes) 分鐘沒說話就收起來。麥克風只在你說話時打開。"
}

/// The button, with the level and the clock above it while it listens.
private struct ListeningControls: View {
    let model: DictationModel

    var body: some View {
        VStack(spacing: 10) {
            if model.dictation.phase == .listening {
                HStack(spacing: 12) {
                    LevelBars(level: model.level)
                    Text(PhoneDictation.clock(model.elapsed, of: model.limit))
                        .font(.callout.monospacedDigit())
                        .foregroundStyle(.secondary)
                }
                .frame(height: 28)
            } else if let remark = model.remark {
                Text(remark)
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .frame(minHeight: 28)
            } else {
                Color.clear.frame(height: 28)
            }
            Button(action: model.tap) {
                // The keyboard's button is the same view, larger; `ButtonFace`.
                RoundFace(
                    face: model.dictation.face(engineIsReady: model.engineStatus == .ready),
                    diameter: 84)
            }
            .buttonStyle(.plain)
            .disabled(!model.dictation.acceptsTap)
            .accessibilityLabel(caption)
            Text(caption)
                .font(.footnote)
                .foregroundStyle(.secondary)
        }
        .padding(.horizontal, 20)
        .padding(.top, 12)
        .padding(.bottom, 8)
        .frame(maxWidth: .infinity)
        .background(.bar)
    }

    private var caption: String {
        switch model.dictation.phase {
        case .idle: "點一下開始說"
        case .opening: "麥克風啟動中…"
        case .listening: "點一下結束"
        case .recognising: "辨識中…"
        }
    }
}

/// What the screen shows while a recording that came by a trip is in front: that the
/// app is listening, with the level and the clock, one line, and a small 取消.
///
/// **No button here is the way to finish.** The sentence is finished on the keyboard,
/// in the app the person was typing in, which is where it is typed. 取消 ends the
/// recording and keeps what was said on this app's list, as the keyboard's own cancel
/// does; it is a word and not a button to look at, so that it is not pressed for done.
private struct TripControls: View {
    let model: DictationModel
    let trip: Trip

    var body: some View {
        VStack(spacing: 14) {
            Spacer(minLength: 12)
            Text(model.dictation.phase == .listening ? "聆聽中" : "麥克風啟動中…")
                .font(.title2.weight(.semibold))
            HStack(spacing: 12) {
                LevelBars(level: model.level)
                Text(PhoneDictation.clock(model.elapsed, of: model.limit))
                    .font(.callout.monospacedDigit())
                    .foregroundStyle(.secondary)
            }
            .frame(height: 28)
            .opacity(model.dictation.phase == .listening ? 1 : 0)
            Text(TripWords.line(for: trip))
                .font(.callout)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
            Spacer(minLength: 12)
            Button(TripWords.cancel, action: model.cancelTrip)
                .font(.footnote)
                .foregroundStyle(.secondary)
                .buttonStyle(.plain)
                .padding(.vertical, 12)
                .padding(.horizontal, 24)
                .contentShape(Rectangle())
                .accessibilityHint("結束錄音，句子留在 SayingType 裡")
                .padding(.bottom, 8)
        }
        .padding(.horizontal, 24)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

/// How loud it is, as a row of bars, so that a person can see they are being heard.
private struct LevelBars: View {
    let level: Float

    private static let shape: [CGFloat] = [0.45, 0.7, 1, 0.8, 0.55, 0.9, 0.65, 0.4]

    var body: some View {
        // A quiet voice is a small number: the root of it is what looks like loudness.
        let loudness = CGFloat(min(1, max(0, level)).squareRoot())
        HStack(spacing: 3) {
            ForEach(Self.shape.indices, id: \.self) { index in
                Capsule()
                    .fill(Color.red)
                    .frame(width: 4, height: 4 + 22 * loudness * Self.shape[index])
            }
        }
        .frame(height: 28)
        .animation(.linear(duration: 0.05), value: level)
    }
}

/// A line that something is wrong, which stays until it is not.
private struct Notice: View {
    let text: String

    var body: some View {
        Label(text, systemImage: "exclamationmark.triangle.fill")
            .font(.callout)
            .padding(12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(.yellow.opacity(0.18), in: RoundedRectangle(cornerRadius: 10))
    }
}

/// What this test build found, for whoever is trying it to read back.
private struct TestFacts: View {
    let model: DictationModel
    @State private var isOpen = Demo.screen == "facts"

    var body: some View {
        DisclosureGroup("測試資訊", isExpanded: $isOpen) {
            VStack(alignment: .leading, spacing: 6) {
                fact("辨識引擎", engine)
                fact("字典和規則", pipeline)
                fact("和鍵盤共用的資料夾", model.sharedFolder == nil ? "沒有" : "有")
                fact("鍵盤待命", model.standby.isUp ? "待命中" : "沒有待命")
                if let newest = model.sentences.first, newest.recorded > 0 {
                    fact(
                        "上一句",
                        String(format: "錄音 %.1f 秒，辨識 %.2f 秒", newest.recorded, newest.took)
                            + writer(of: newest))
                }
                if model.recogniser == .model, let left = PhoneModel.memoryLeft {
                    fact("app 還能用的記憶體", "\(left) MB")
                }
                if let trip = model.trip {
                    // How the last press that brought the app forward went. Never
                    // which app it came from: a trip has no room for that.
                    fact("上一次從鍵盤跳過來", TripWords.outcome(of: trip))
                    fact("試過的方法", TripWords.tried(in: trip))
                    fact("原本的 app", TripWords.host(in: trip))
                    fact("小視窗", TripWords.window(in: trip))
                    fact("按下後幾毫秒開始", TripWords.began(of: trip))
                    fact("開始後幾毫秒", TripWords.times(of: trip))
                }
            }
            .padding(.top, 6)
        }
        .font(.footnote)
        .foregroundStyle(.secondary)
        .padding(.top, 8)
    }

    /// How much is in force, so that a person can see whether files of their own, put
    /// there over the cable, were read.
    private var pipeline: String {
        guard let facts = model.pipelineFacts else { return "沒有載入" }
        var words = "\(facts.terms) 個詞、\(facts.rules) 條規則；你自己的檔案讀了 \(facts.ownFiles) 個"
        if facts.leftOut > 0 { words += "，\(facts.leftOut) 個讀不進來" }
        return words
    }

    private var engine: String {
        let builtIn =
            switch model.engineStatus {
            case .preparing: "手機內建，準備中"
            case .ready: "手機內建，只在裝置上辨識"
            case .unavailable: "手機內建，不能用"
            }
        guard model.recogniser == .model else { return builtIn }
        let standing = ModelStanding(chosen: .model, files: model.modelFiles, use: model.modelUse)
        let state = RecogniserWords.state(standing, isChosen: true).map { "（\($0)）" } ?? ""
        return "\(PhoneModel.shownName)\(state)；\(builtIn)"
    }

    /// Which recogniser wrote a sentence, said only where there is a choice to speak of.
    private func writer(of sentence: DictationModel.Sentence) -> String {
        guard model.recogniser == .model || sentence.writer == .model else { return "" }
        return sentence.writer == .model ? "，0.6B 寫的" : "，內建寫的"
    }

    private func fact(_ name: String, _ value: String) -> some View {
        HStack(alignment: .firstTextBaseline) {
            Text(name)
            Spacer(minLength: 12)
            Text(value).multilineTextAlignment(.trailing)
        }
    }
}
