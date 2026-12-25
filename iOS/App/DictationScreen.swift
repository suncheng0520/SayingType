import SayingTypePhone
import SwiftUI

/// The app's one screen: what was said, newest first, above the button that listens.
struct DictationScreen: View {
    let model: DictationModel
    @State private var showsKeyboardSteps = Demo.screen != nil

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                ScrollView {
                    VStack(alignment: .leading, spacing: 16) {
                        warnings
                        if let newest = model.sentences.first {
                            NewestSentence(sentence: newest, model: model)
                            earlier
                        } else {
                            welcome
                        }
                        TestFacts(model: model)
                    }
                    .padding(16)
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                Divider()
                ListeningControls(model: model)
            }
            .navigationTitle("SayingType")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("鍵盤", systemImage: "keyboard") { showsKeyboardSteps = true }
                }
                if !model.sentences.isEmpty {
                    ToolbarItem(placement: .topBarLeading) {
                        Button("清除") { model.clear() }
                    }
                }
            }
            .sheet(isPresented: $showsKeyboardSteps) { KeyboardSteps() }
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
            Text("文字會出現在這裡，可以複製，或交給 SayingType 鍵盤打進別的 app。聲音和文字都留在這支手機上。")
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

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(sentence.text)
                .font(.title3)
                .textSelection(.enabled)
                .frame(maxWidth: .infinity, alignment: .leading)
            if sentence.recognised != sentence.text {
                Text("聽到的是：\(sentence.recognised)")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .textSelection(.enabled)
            }
            HStack(spacing: 12) {
                Button("複製", systemImage: "doc.on.doc") { model.copy(sentence) }
                    .buttonStyle(.borderedProminent)
                Button("交給鍵盤", systemImage: "keyboard") { model.handToKeyboard(sentence) }
                    .buttonStyle(.bordered)
                    .disabled(model.sharedFolder == nil)
            }
            if let note = model.note {
                Text(note)
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
        }
        .padding(16)
        .background(.quaternary.opacity(0.5), in: RoundedRectangle(cornerRadius: 14))
    }
}

/// The button, with the level and the clock above it while it listens.
private struct ListeningControls: View {
    let model: DictationModel

    var body: some View {
        VStack(spacing: 10) {
            if model.dictation.phase == .listening {
                HStack(spacing: 12) {
                    LevelBars(level: model.level)
                    Text(Self.clock(model.elapsed, of: model.limit))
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
                ZStack {
                    Circle().fill(colour)
                    glyph
                }
                .frame(width: 84, height: 84)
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

    private var colour: Color {
        switch model.dictation.phase {
        case .idle: model.engineStatus == .ready ? .accentColor : .gray
        case .listening: .red
        case .opening, .recognising: .gray
        }
    }

    @ViewBuilder private var glyph: some View {
        switch model.dictation.phase {
        case .idle:
            Image(systemName: "mic.fill").font(.system(size: 32)).foregroundStyle(.white)
        case .listening:
            Image(systemName: "stop.fill").font(.system(size: 28)).foregroundStyle(.white)
        case .opening, .recognising:
            ProgressView().tint(.white)
        }
    }

    private var caption: String {
        switch model.dictation.phase {
        case .idle: "點一下開始說"
        case .opening: "麥克風啟動中…"
        case .listening: "點一下結束"
        case .recognising: "辨識中…"
        }
    }

    /// How long it has listened, and in the last quarter of a minute how long is left.
    static func clock(_ elapsed: TimeInterval, of limit: TimeInterval) -> String {
        let left = Int((limit - elapsed).rounded(.up))
        if left <= 15 { return "還剩 \(max(0, left)) 秒" }
        let seconds = Int(elapsed)
        return String(format: "%d:%02d", seconds / 60, seconds % 60)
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

    var body: some View {
        DisclosureGroup("測試資訊") {
            VStack(alignment: .leading, spacing: 6) {
                fact("辨識引擎", engine)
                fact("字典和規則", model.pipelineProblem == nil ? "已載入" : "有問題")
                fact("和鍵盤共用的資料夾", model.sharedFolder == nil ? "沒有" : "有")
                if let newest = model.sentences.first, newest.recorded > 0 {
                    fact(
                        "上一句",
                        String(format: "錄音 %.1f 秒，辨識 %.2f 秒", newest.recorded, newest.took))
                }
            }
            .padding(.top, 6)
        }
        .font(.footnote)
        .foregroundStyle(.secondary)
        .padding(.top, 8)
    }

    private var engine: String {
        switch model.engineStatus {
        case .preparing: "手機內建，準備中"
        case .ready: "手機內建，只在裝置上辨識"
        case .unavailable: "手機內建，不能用"
        }
    }

    private func fact(_ name: String, _ value: String) -> some View {
        HStack(alignment: .firstTextBaseline) {
            Text(name)
            Spacer(minLength: 12)
            Text(value).multilineTextAlignment(.trailing)
        }
    }
}
