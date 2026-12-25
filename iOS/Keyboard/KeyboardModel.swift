import Observation
import SayingTypePhone
import os

/// What the keyboard shows and what its keys do.
///
/// The keyboard is a program of its own with very little memory, so it holds nothing of
/// the text pipeline: no dictionary, no rules, no engine. In this build it does three
/// things. It types the sentence the app left for it. It tries whether it may listen
/// itself, and says what the system answered. And it has the few keys without which a
/// keyboard is a trap: the next keyboard, a space, a delete and a return.
///
/// **It reads nothing of what is typed around it.** It asks the text field for no context
/// before or after the cursor, and it sends nothing anywhere: there is no network code in
/// it, with Full Access or without.
@MainActor
@Observable
final class KeyboardModel {

    private static let log = Logger(subsystem: "dev.sayingtype.SayingType", category: "keyboard")

    /// Whether the person has allowed Full Access, as the system reports it.
    var hasFullAccess = false
    /// Whether the system wants this keyboard to draw the key that changes keyboard.
    var needsGlobe = true
    private(set) var status = ""
    private(set) var isProbing = false

    /// Set by the controller, which is the one that can reach the text field.
    @ObservationIgnored var insert: (String) -> Void = { _ in }
    @ObservationIgnored var deleteBackward: () -> Void = {}
    @ObservationIgnored var nextKeyboard: () -> Void = {}

    /// The keyboard came up.
    func appeared() {
        // What is there is said before what the system says ought to be: a sentence that
        // can be read is waiting, whatever Full Access is reported as.
        if store?.waiting() != nil {
            status = "有一句等著：按「貼上剛才那句」。"
        } else if !hasFullAccess {
            status = "還沒打開「允許完整取用」，讀不到 app 交來的句子。"
        } else {
            status = "在 SayingType app 裡說一句，按「交給鍵盤」，再回來貼上。"
        }
    }

    /// Types the sentence the app left, once.
    func pasteWaiting() {
        guard let store else {
            status =
                hasFullAccess
                ? "讀不到和 app 共用的資料夾。"
                : "要先打開「允許完整取用」，才讀得到 app 交來的句子。"
            Self.log.error("the shared folder is not available to the keyboard")
            return
        }
        switch store.take() {
        case .sentence(let handoff):
            insert(handoff.text)
            status = "已貼上。"
            Self.log.notice("a sentence from the app was typed, \(handoff.text.count) characters")
        case .nothing:
            status = "沒有等著的句子。先在 SayingType app 裡說一句，按「交給鍵盤」。"
        case .stuck:
            // Typed now, it would be typed again at every press until it grew too old.
            status = "有一句等著，但鍵盤刪不掉它，所以沒有貼上。打開「允許完整取用」再試。"
            Self.log.error("a waiting sentence could not be removed, and was not typed")
        }
    }

    /// Tries whether this keyboard may listen, and says what happened.
    func probe() {
        guard !isProbing else { return }
        isProbing = true
        status = "正在試錄兩秒，請說幾個字…"
        Task {
            let finding = await MicrophoneProbe.run()
            status = Self.words(for: finding)
            isProbing = false
        }
    }

    private var store: HandoffStore? {
        SharedContainer.directory().map { HandoffStore(directory: $0) }
    }

    static func words(for finding: MicrophoneProbe.Finding) -> String {
        if finding.heardSound {
            return String(format: "鍵盤錄得到聲音：最大音量 %.3f。", finding.peak)
        }
        switch finding.stage {
        case .heard:
            return "麥克風開了，但只有靜音（\(finding.frames) 個樣本）。"
        case .permission:
            return "鍵盤拿不到麥克風權限（系統回答 \(finding.permission)）。先在 app 裡錄一次再試。"
        case .category, .activation, .input, .engine:
            let code = finding.code.map { "，錯誤碼 \($0)" } ?? ""
            return "系統不讓鍵盤錄音：停在「\(name(of: finding.stage))」\(code)。"
        }
    }

    private static func name(of stage: MicrophoneProbe.Stage) -> String {
        switch stage {
        case .permission: "詢問權限"
        case .category: "設定錄音類別"
        case .activation: "啟用錄音"
        case .input: "找麥克風"
        case .engine: "啟動錄音引擎"
        case .heard: "錄音"
        }
    }
}
