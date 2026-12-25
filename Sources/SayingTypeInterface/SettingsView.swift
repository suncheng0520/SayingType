import AppKit
import SayingTypeCore
import SayingTypePlatform
import SwiftUI

/// The settings window's contents.
///
/// Everything here changes `AppSettings` and nothing else. What a change then does, such
/// as loading another model, is the controller's business, and it hears of it from the
/// settings, not from this view.
struct SettingsView: View {
    @Bindable var settings: AppSettings
    let status: DictationStatus
    /// Puts the indicator on screen for a while, to be looked at and moved.
    var showIndicator: () -> Void = {}
    /// Deletes every sentence kept on disk.
    var deleteKeptHistory: () -> Void = {}
    @State var isAskingToDelete = false

    /// What is connected, looked at again every couple of seconds while the window is
    /// open, because the list changes when headphones are put on.
    @State var devices: [InputDevice] = []
    @State var systemInput: InputDevice?
    @State var microphone: PermissionState = .notDetermined
    @State var accessibility: PermissionState = .denied

    /// False when the view is only being drawn, as in a test, and should stay as given.
    var isLive = true

    var body: some View {
        Form {
            dictation
            recognition
            permissions
            dictionary
            keeping
        }
        .formStyle(.grouped)
        .frame(width: 520)
        .frame(minHeight: 560)
        .task {
            guard isLive else { return }
            while !Task.isCancelled {
                refresh()
                try? await Task.sleep(for: .seconds(2))
            }
        }
    }

    // MARK: - Sections

    private var dictation: some View {
        Section {
            Picker("開始聽寫", selection: $settings.trigger) {
                ForEach(Trigger.offered, id: \.trigger) { option in
                    Text(option.title).tag(option.trigger)
                }
                if !Trigger.offered.contains(where: { $0.trigger == settings.trigger }),
                    case .chord(let shortcut) = settings.trigger
                {
                    Text("\(shortcut.description)・按一下開始，再按一下結束")
                        .tag(settings.trigger)
                }
            }
            if status.isWaitingForHoldPermission {
                note(
                    "\(ModifierHoldMonitor.keyTitle) 要有輔助使用權限才偵測得到，在那之前先用別的按鍵。"
                        + "現在：\(status.triggerHint)",
                    warning: true)
            }

            Toggle("也可以用滑鼠開始聽寫", isOn: $settings.startsByMouse)
            if settings.startsByMouse {
                Picker("按住左鍵幾秒開始", selection: $settings.mouseHoldSeconds) {
                    ForEach(MouseHoldPolicy.offeredSeconds, id: \.self) { seconds in
                        Text("\(seconds) 秒").tag(seconds)
                    }
                }
            }
            note(
                Self.mouseNote(
                    on: settings.startsByMouse, seconds: settings.mouseHoldSeconds,
                    sounds: settings.playsStartCue))
            if settings.startsByMouse, status.isWaitingForMousePermission {
                note("要有輔助使用權限才偵測得到滑鼠，在那之前這個方式不會作用。", warning: true)
            }

            Picker("麥克風", selection: microphoneChoice) {
                Text(systemInput.map { "跟隨系統（目前是\($0.name)）" } ?? "跟隨系統")
                    .tag(String?.none)
                Divider()
                ForEach(devices) { device in
                    Text(device.name).tag(Optional(device.uid))
                }
                if let missing = missingMicrophone {
                    Text("\(missing)（沒有連接）").tag(settings.microphoneUID)
                }
            }
            if missingMicrophone != nil {
                note("選的麥克風沒有連接，暫時跟隨系統的輸入。接回來之後會自動改用它。", warning: true)
            } else {
                note("固定一支麥克風之後，戴上藍牙耳機也不會改用耳機收音。")
            }

            Toggle("可以開始說話時播放提示音", isOn: $settings.playsStartCue)
            Toggle("按下按鍵就先開麥克風", isOn: $settings.opensMicrophoneEarly)
            note(
                settings.opensMicrophoneEarly
                    ? "按下\(ModifierHoldMonitor.keyTitle) 的瞬間就開始準備麥克風，按住半秒就能說。"
                        + "把\(ModifierHoldMonitor.keyTitle) 當快捷鍵用時，麥克風指示燈會閃一下；"
                        + "開始之前的聲音不會保留。藍牙耳機的麥克風不會提早開。"
                    : "確定是按住之後才開麥克風，大約要多等半秒。")

            Picker("一次最多錄多久", selection: $settings.recordingMinutes) {
                ForEach(RecordingLimit.offered, id: \.self) { minutes in
                    Text("\(minutes) 分鐘").tag(minutes)
                }
            }
            note(Self.limitNote)

            Toggle("說話時顯示文字", isOn: $settings.showsLivePreview)
            if let words = Self.previewNote(
                on: settings.showsLivePreview, engineCan: status.canPreview)
            {
                note(words)
            }
            Toggle("輸入完成時顯示提示", isOn: $settings.showsResults)
            if !settings.showsResults {
                note("輸入失敗時還是會顯示原因。")
            }

            LabeledContent("指示器透明度") {
                HStack(spacing: 8) {
                    Slider(
                        value: $settings.indicatorTransparency,
                        in: AppSettings.indicatorTransparencies, step: 0.05
                    )
                    .labelsHidden()
                    .frame(width: 180)
                    Text(Self.percent(settings.indicatorTransparency))
                        .monospacedDigit()
                        .foregroundStyle(.secondary)
                        .frame(width: 40, alignment: .trailing)
                }
            }
            LabeledContent("指示器位置") {
                HStack(spacing: 8) {
                    Button("放回原位") { settings.indicatorPlace = nil }
                        .disabled(settings.indicatorPlace == nil)
                    Button("顯示指示器", action: showIndicator)
                }
            }
            note("按「顯示指示器」，再用滑鼠把它拖到想要的位置，之後都會出現在那裡。聽寫時也能拖，不會中斷聽寫。")
        } header: {
            Text("聽寫")
        }
    }

    private var recognition: some View {
        Section {
            Picker("模型", selection: $settings.model) {
                ForEach(settings.models) { model in
                    Text(model.title).tag(model.name)
                }
            }
            LabeledContent("狀態") { modelStatus }
            Picker("處理方式", selection: $settings.mode) {
                ForEach(AppSettings.modes, id: \.mode) { option in
                    Text(option.title).tag(option.mode)
                }
            }
            Picker("情境", selection: $settings.profile) {
                ForEach(AppSettings.profiles, id: \.name) { option in
                    Text(option.title).tag(option.name)
                }
            }
            Toggle("去掉停頓時的「嗯」", isOn: $settings.dropsHesitations)
                .disabled(!settings.mode.usesDictionary)
            note(Self.hesitationNote(on: settings.dropsHesitations, mode: settings.mode))
            Toggle("句尾不加句號", isOn: $settings.dropsFinalFullStop)
                .disabled(!settings.mode.usesDictionary)
            note(Self.fullStopNote(on: settings.dropsFinalFullStop, mode: settings.mode))
            Toggle("一串數字寫成阿拉伯數字", isOn: $settings.writesDigitsAsFigures)
                .disabled(!settings.mode.usesDictionary)
            note(Self.digitsNote(on: settings.writesDigitsAsFigures, mode: settings.mode))
        } header: {
            Text("辨識")
        } footer: {
            footnote("所有辨識和處理都在這台 Mac 上完成，聲音和文字不會離開這台電腦。")
        }
    }

    @ViewBuilder private var modelStatus: some View {
        switch status.state {
        case .loading:
            Label {
                Text(status.modelIsInstalled ? "載入中…" : "第一次使用，正在下載並載入，需要幾分鐘")
            } icon: {
                Image(systemName: "arrow.down.circle")
            }
            .foregroundStyle(.secondary)
        case .failed(let reason):
            Label {
                Text("無法使用：\(reason)")
                    .fixedSize(horizontal: false, vertical: true)
            } icon: {
                Image(systemName: "exclamationmark.triangle.fill")
            }
            .foregroundStyle(Color(nsColor: .systemOrange))
        case .ready, .recording, .thinking:
            Label("已就緒", systemImage: "checkmark.circle.fill")
                .foregroundStyle(Color(nsColor: .systemGreen))
        }
    }

    private var permissions: some View {
        Section {
            PermissionRow(
                title: "麥克風", purpose: "聽見你說的話。", state: microphone,
                grant: {
                    Task {
                        _ = await Permissions.requestMicrophone()
                        Permissions.openSettings(for: .microphone)
                    }
                })
            PermissionRow(
                title: "輔助使用",
                purpose: settings.startsByMouse
                    ? "把文字輸入到游標的位置，以及偵測\(ModifierHoldMonitor.keyTitle) 和滑鼠。"
                    : "把文字輸入到游標的位置，以及偵測\(ModifierHoldMonitor.keyTitle)。",
                state: accessibility,
                grant: {
                    // Asking first matters: a process that has never asked does not appear
                    // in the System Settings list at all.
                    Permissions.requestAccessibility()
                    Permissions.openSettings(for: .accessibility)
                })
        } header: {
            Text("權限")
        }
    }

    private var dictionary: some View {
        Section {
            LabeledContent("個人字典") {
                Button("在 Finder 中顯示") { reveal(UserLocations.dictionaryDirectory) }
            }
            LabeledContent("個人規則") {
                Button("在 Finder 中顯示") { reveal(UserLocations.rulesDirectory) }
            }
            if !status.personalFileProblems.isEmpty {
                VStack(alignment: .leading, spacing: 4) {
                    Label("有檔案讀不進來，已略過；其餘照常運作", systemImage: "exclamationmark.triangle.fill")
                        .foregroundStyle(.orange)
                    ForEach(status.personalFileProblems, id: \.self) { problem in
                        Text(problem)
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                            .textSelection(.enabled)
                    }
                }
            }
        } header: {
            Text("字典與規則")
        } footer: {
            footnote(
                "放在這兩個資料夾的詞彙和規則只留在這台 Mac 上，和內建的衝突時以你的為準。"
                    + "修改存檔後，下一句就會生效。")
        }
    }

    private var keeping: some View {
        Section {
            Toggle("在這台 Mac 上保留聽寫的句子", isOn: $settings.keepsHistory)
            note(
                Self.keepingNote(
                    on: settings.keepsHistory, kept: status.keptHistory.sentences))
            if settings.keepsHistory || status.keptHistory.sentences > 0 {
                LabeledContent("已保留") {
                    HStack(spacing: 8) {
                        Text(Self.keptLine(status.keptHistory))
                            .monospacedDigit()
                            .foregroundStyle(.secondary)
                        Button("全部刪除…", role: .destructive) { isAskingToDelete = true }
                            .disabled(status.keptHistory.sentences == 0)
                    }
                }
                .confirmationDialog(
                    "刪除保留的 \(status.keptHistory.sentences) 句？", isPresented: $isAskingToDelete
                ) {
                    Button("刪除", role: .destructive, action: deleteKeptHistory)
                } message: {
                    Text("這台 Mac 上保留的句子會全部刪掉，歷史記錄的列表也會清空。刪掉的找不回來。")
                }
            }
            if let problem = status.historyProblem {
                note(problem, warning: true)
            }
        } header: {
            Text("歷史記錄")
        } footer: {
            footnote("只存文字，不存聲音，也不記在哪個 app 裡說的，檔案只有你的帳號讀得到，不會離開這台電腦。")
        }
    }

    // MARK: - Pieces

    /// The chosen device's name while it is not among those connected.
    private var missingMicrophone: String? {
        guard let uid = settings.microphoneUID,
            !devices.contains(where: { $0.uid == uid })
        else { return nil }
        return settings.microphoneName ?? "先前選的麥克風"
    }

    private var microphoneChoice: Binding<String?> {
        Binding(
            get: { settings.microphoneUID },
            set: { uid in
                // The entry for a device that is not connected leads back to itself.
                guard uid != settings.microphoneUID else { return }
                settings.chooseMicrophone(devices.first { $0.uid == uid })
            }
        )
    }

    /// What happens at the limit, with nothing left out: the recording stops while the key
    /// is still down, and what is said from then on is lost.
    static let limitNote =
        "剩 \(Int(RecordingLimit.notice)) 秒時會響兩聲，到上限再響一聲並停止錄音，把前面說的打出來。"
        + "之後說的不會錄到，要繼續請放開按鍵再按一次。"

    /// How the mouse begins and ends a recording, while it does; and, while it does not,
    /// what turning it on watches.
    static func mouseNote(on: Bool, seconds: Int, sounds: Bool) -> String {
        guard on else {
            return "打開後，按住滑鼠左鍵不動幾秒就開始聽寫，手不用一直按著，結束也只用滑鼠。"
                + "為此 SayingType 會留意每次按下的是哪個滑鼠鍵、按著時游標有沒有移動，不記錄位置。"
        }
        return "在要打字的地方按住左鍵不動 \(seconds) 秒，游標旁的圓圈一滿\(sounds ? "、響一聲" : "")"
            + "就開始聽寫，不必等放開，之後手也不用按著。"
            + "開始後請先放開再移動：按著移動是拖曳，會選取文字，聽寫的內容會蓋掉選取的部分"
            + "（多半可在那個程式按 ⌘Z 復原），錄音也不會因此停下。"
            + "滑鼠中鍵點兩下或點一下指示器，結束並輸入；按 Esc 取消。錄音時點別的地方不會中斷。"
            + "圓圈滿之前游標一移動，那一下就不算，拖曳和選字不會開始聽寫。"
    }

    /// What keeping does while it is off, and while it is on how much is kept, what
    /// switching it off does, and what clearing the list does not.
    static func keepingNote(on: Bool, kept: Int) -> String {
        guard on else {
            return "打開後，聽寫的句子會存在這台 Mac 上：重新開啟 app 歷史記錄還在，"
                + "也能統計你常說的詞、找出念起來一樣而寫錯的詞，提議加進字典，由你決定要不要加。"
                + (kept > 0 ? "之前保留的 \(kept) 句還在，要刪請按「全部刪除」。" : "")
        }
        return "最多保留最近 \(HistoryStore.capacity.formatted()) 句或 "
            + "\(HistoryStore.byteCapacity / 1024 / 1024) MB，更舊的會自動刪掉。"
            + "關掉之後不再保留新的句子，已經保留的不會刪除。"
            + "選單和歷史記錄視窗的「清除歷史記錄」只清空列表，不會刪掉保留的句子。"
    }

    /// How many sentences are kept, and how much room they take.
    static func keptLine(_ kept: HistoryStore.Summary) -> String {
        let size = ByteCountFormatter.string(fromByteCount: Int64(kept.bytes), countStyle: .file)
        return "\(kept.sentences.formatted()) 句・\(size)"
    }

    static func percent(_ share: Double) -> String { "\(Int((share * 100).rounded()))%" }

    /// What the hesitation switch does, said exactly, because it is the one setting here
    /// that takes out something that was said.
    static func hesitationNote(on: Bool, mode: Mode) -> String {
        guard mode.usesDictionary else { return "「原樣」不套用規則，這個選項不會作用。" }
        return on
            ? "自成一小句的「嗯、呃、哦、喔、欸」不會打出來，例如「嗯，我覺得可以」會打成「我覺得可以」。"
                + "句子裡面的不動，整句只有「嗯」時照樣打出來。去掉了什麼，歷史記錄視窗看得到。"
            : "想事情時發出的聲音，有時會被聽成「嗯，」或「哦。」打出來。"
                + "打開後，自成一小句的這類字不會打出來。"
    }

    /// What the preview switch offers while it is off, and why it shows nothing with an
    /// engine that is not quick enough. Nothing when it is on and working.
    static func previewNote(on: Bool, engineCan: Bool) -> String? {
        guard on else { return "打開後，說話時文字會跟著出現在指示器裡。打進去的內容不受影響。" }
        return engineCan ? nil : "目前的模型不夠快，說話時不會顯示文字。"
    }

    /// What the full stop switch does, and what it leaves alone.
    static func fullStopNote(on: Bool, mode: Mode) -> String {
        guard mode.usesDictionary else { return "「原樣」不套用規則，這個選項不會作用。" }
        return on
            ? "每次聽寫最後的句號不會打出來，例如「我覺得可以。」會打成「我覺得可以」。"
                + "中間的句號、問號和驚嘆號都留著。"
            : "有些引擎每次放開按鍵都會補上句號，一段話分幾次講就成了好幾句。"
                + "打開後，最後那個句號不會打出來。"
    }

    /// What the digits switch writes, and what it leaves alone.
    static func digitsNote(on: Bool, mode: Mode) -> String {
        guard mode.usesDictionary else { return "「原樣」不套用規則，這個選項不會作用。" }
        return on
            ? "連著四個以上、一個一個唸的數字會寫成阿拉伯數字，例如「錯誤碼是二零零三」會打成「錯誤碼是2003」。"
                + "「二十三」「三百五十」這類數量、不到四個的（一零一），還有字典裡的詞都不動。"
            : "把數字一個一個唸出來時，有的引擎會寫成國字，例如「二零二六年」。"
                + "打開後，連著四個以上的會寫成「2026年」。"
    }

    private func note(_ text: String, warning: Bool = false) -> some View {
        Label {
            Text(text).fixedSize(horizontal: false, vertical: true)
        } icon: {
            Image(systemName: warning ? "exclamationmark.triangle.fill" : "info.circle")
        }
        .font(.callout)
        .foregroundStyle(warning ? Color(nsColor: .systemOrange) : Color.secondary)
    }

    private func reveal(_ folder: URL) {
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        NSWorkspace.shared.open(folder)
    }

    private func footnote(_ text: String) -> some View {
        Text(text)
            .font(.footnote)
            .foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func refresh() {
        let connected = InputDevices.all()
        if connected != devices { devices = connected }
        let standard = InputDevices.systemDefault()
        if standard != systemInput { systemInput = standard }
        microphone = Permissions.state(of: .microphone)
        accessibility = Permissions.state(of: .accessibility)
    }
}

private struct PermissionRow: View {
    let title: String
    let purpose: String
    let state: PermissionState
    let grant: () -> Void

    var body: some View {
        HStack(alignment: .center) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                Text(purpose)
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 12)
            if state == .granted {
                Label("已允許", systemImage: "checkmark.circle.fill")
                    .foregroundStyle(Color(nsColor: .systemGreen))
            } else {
                Button("開啟系統設定…", action: grant)
            }
        }
    }
}

/// The settings window: an ordinary window, and the one thing in the app that does take
/// focus, because it is asked for.
@MainActor
package final class SettingsWindow {
    private let settings: AppSettings
    private let status: DictationStatus
    private let showIndicator: () -> Void
    private let deleteKeptHistory: () -> Void
    private var window: NSWindow?

    package init(
        settings: AppSettings, status: DictationStatus, showIndicator: @escaping () -> Void,
        deleteKeptHistory: @escaping () -> Void
    ) {
        self.settings = settings
        self.status = status
        self.showIndicator = showIndicator
        self.deleteKeptHistory = deleteKeptHistory
    }

    package func show() {
        if window == nil {
            let controller = NSHostingController(
                rootView: SettingsView(
                    settings: settings, status: status, showIndicator: showIndicator,
                    deleteKeptHistory: deleteKeptHistory))
            let window = NSWindow(contentViewController: controller)
            window.title = "SayingType 設定"
            window.styleMask = [.titled, .closable]
            window.isReleasedWhenClosed = false
            window.setContentSize(NSSize(width: 520, height: 720))
            window.center()
            self.window = window
        }
        // The app has no Dock icon and is never in front of its own accord, so it has to
        // ask, or the window opens behind whatever the person is looking at.
        NSApp.activate(ignoringOtherApps: true)
        window?.makeKeyAndOrderFront(nil)
    }
}
