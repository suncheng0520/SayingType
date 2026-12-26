import SwiftUI

/// How to switch the keyboard on, which only the person can do, in the system's settings.
///
/// The words about Full Access are a first draft. What they should say to someone who
/// was not here is the user's to decide, and is not decided.
struct KeyboardSteps: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openURL) private var openURL
    @State private var tried = ""
    @FocusState private var isTrying: Bool

    var body: some View {
        NavigationStack {
            List {
                Section("打開鍵盤") {
                    step(1, "打開「設定」→「一般」→「鍵盤」→「鍵盤」→「加入新鍵盤…」，選 SayingType。")
                    step(2, "回到鍵盤列表，點 SayingType，打開「允許完整取用」。")
                    step(3, "回到這個 app，打開「鍵盤待命」。畫面上會留一個小視窗。")
                    step(
                        4,
                        "在任何可以打字的地方，長按鍵盤左下角的地球，切到 SayingType，"
                            + "按麥克風鍵說話，說完再按一次。")
                }
                Section("在這裡試試") {
                    // Somewhere to try the keyboard without leaving for another app. What
                    // is typed here stays in this field and goes when the page does.
                    TextField("點這裡，切到 SayingType 鍵盤", text: $tried, axis: .vertical)
                        .lineLimit(2...5)
                        .focused($isTrying)
                }
                Section("為什麼要完整取用") {
                    Text(
                        "鍵盤和這個 app 是兩個程式，而且系統不讓鍵盤自己錄音。打開完整取用，"
                            + "鍵盤才叫得到這個 app 替它聽，也才讀得到 app 交回來的那一句。"
                    )
                    Text("系統會警告鍵盤可以把你打的字傳出去。SayingType 不連網路，聲音和文字都不離開這支手機。")
                }
                Section {
                    Button("打開 SayingType 的設定") {
                        if let url = URL(string: UIApplication.openSettingsURLString) {
                            openURL(url)
                        }
                    }
                }
            }
            .onAppear { isTrying = Demo.screen == "typing" }
            .navigationTitle("SayingType 鍵盤")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) { Button("完成") { dismiss() } }
            }
        }
    }

    private func step(_ number: Int, _ text: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Text("\(number)")
                .font(.callout.monospacedDigit().bold())
                .foregroundStyle(.secondary)
            Text(text)
        }
    }
}
