import Foundation
import Observation

/// Which explanations are open in the settings window.
///
/// A setting's explanation is not shown until the mark on its row is pressed, and then it
/// opens under that row. The window had ten of them in view as it opened, one under
/// nearly every setting, and the person using it said the settings were hard to find
/// among the words.
///
/// **Nothing here is saved.** Every explanation is closed when the window opens, and
/// closed again the next time it does. A warning is not an explanation and is never one
/// of these: a permission that is missing or a microphone that is not connected is said
/// whether or not anybody asks.
@MainActor @Observable
package final class SettingsNotes {

    /// An explanation, by the setting it explains.
    package enum Note: String, CaseIterable, Sendable {
        case mouse, microphone, earlyMicrophone, limit, preview, results, indicatorPlace
        case hesitation, fullStop, digits
        case keeping

        /// The setting's name, as its row says it. The row takes it from here, so the
        /// mark is never named for something the row does not say.
        package var title: String {
            switch self {
            case .mouse: "也可以用滑鼠開始聽寫"
            case .microphone: "麥克風"
            case .earlyMicrophone: "按下按鍵就先開麥克風"
            case .limit: "一次最多錄多久"
            case .preview: "說話時顯示文字"
            case .results: "輸入完成時顯示提示"
            case .indicatorPlace: "指示器位置"
            case .hesitation: "去掉「嗯、呃」和重複的詞"
            case .fullStop: "句尾加句號"
            case .digits: "一串數字寫成阿拉伯數字"
            case .keeping: "在這台 Mac 上保留聽寫的句子"
            }
        }

        /// What the mark is called to somebody who cannot see it: every mark looks the
        /// same, so each is named for its setting.
        package var markLabel: String { "「\(title)」的說明" }
    }

    package private(set) var open: Set<Note>

    package init(open: Set<Note> = []) {
        self.open = open
    }

    package func isOpen(_ note: Note) -> Bool { open.contains(note) }

    /// Opens a closed explanation and closes an open one. The others stay as they are.
    package func toggle(_ note: Note) {
        if open.contains(note) {
            open.remove(note)
        } else {
            open.insert(note)
        }
    }

    package func closeAll() {
        guard !open.isEmpty else { return }
        open.removeAll()
    }

    /// Whether a mark's explanation is showing, in words, for the same listener.
    package static func markValue(open: Bool) -> String { open ? "已展開" : "已收合" }
}
