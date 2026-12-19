import AppKit
import SayingTypeCore
import SayingTypePlatform
import SwiftUI
import Testing

@testable import SayingTypeInterface

@Suite("The indicator")
@MainActor
struct IndicatorTests {

    @Test("is narrow for a short line and wide for a long one")
    func widthFollowsTheStatus() {
        #expect(IndicatorContent(glyph: .working, status: "已取消").width == IndicatorContent.narrow)
        #expect(
            IndicatorContent(glyph: .working, status: "放開右 ⌘ 結束・Esc 取消").width
                == IndicatorContent.narrow)
        #expect(
            IndicatorContent(
                glyph: .working, status: "引擎無法使用：模型載入逾時，請到設定裡重新選擇模型，或重新啟動"
            ).width == IndicatorContent.wide)
    }

    @Test("is wide whenever room is kept for words, even before there are any")
    func wideForWords() {
        #expect(
            IndicatorContent(glyph: .working, status: "短", words: "").width
                == IndicatorContent.wide)
    }

    @Test("the panel is given the size its content asks for")
    func panelSize() {
        // Zero is what the first version of the panel answered here, in the real window
        // and nowhere else: every drawing of it was right and nothing showed on screen.
        let panel = FloatingPanel<IndicatorView>(takesClicks: false)
        let notice = panel.size(
            of: IndicatorView(content: IndicatorContent(glyph: .working, status: "已取消")))
        #expect(notice.width == IndicatorContent.narrow)
        #expect(notice.height >= 36 && notice.height <= 60)

        let listening = panel.size(
            of: IndicatorView(
                content: IndicatorContent(
                    glyph: .level([0, 0, 0, 0, 0]), status: "放開右 ⌘ 結束・Esc 取消", words: "")))
        #expect(listening.width == IndicatorContent.wide)
        // Room for two lines of words is kept from the start, so the panel does not grow
        // under the eye when the second line arrives.
        #expect(listening.height > notice.height + 20)
    }

    @Test("a quiet room still moves the bars, and nothing exceeds the top")
    func barHeights() {
        #expect(RecordingIndicator.height(ofPeak: 0) == 0)
        let room = RecordingIndicator.height(ofPeak: 0.008)
        #expect(room > 0.1 && room < 0.25)
        let speech = RecordingIndicator.height(ofPeak: 0.1)
        #expect(speech > 0.5 && speech < 0.6)
        #expect(RecordingIndicator.height(ofPeak: 0.9) == 1)
        #expect(RecordingIndicator.height(ofPeak: -1) == 0)
    }
}

@Suite("The result")
@MainActor
struct ResultContentTests {

    private func text(_ string: String) -> AnnotatedText { AnnotatedText(raw: string) }

    @Test("shows what was heard only when it differs from what was written")
    func heardOnlyWhenDifferent() {
        let same = ResultContent(
            id: 1, recognised: " 我昨天讀《奧德賽》\n", result: text("我昨天讀《奧德賽》"),
            outcome: .inserted)
        #expect(same.heard == nil)

        let different = ResultContent(
            id: 2, recognised: "我昨天讀奧德賽", result: text("我昨天讀《奧德賽》"),
            outcome: .inserted)
        #expect(different.heard == "我昨天讀奧德賽")
    }

    @Test("counts characters, and says nothing about corrections when there were none")
    func summary() {
        let content = ResultContent(
            id: 1, recognised: "卡繆", result: text("卡繆"), outcome: .inserted)
        #expect(content.summary == "2 字")
        #expect(!content.isProblem)
        #expect(content.detail.isEmpty)
    }

    @Test("a failure carries its reason, and offers the settings only when they would help")
    func failures() {
        let refused = ResultContent(
            id: 1, recognised: "卡繆", result: text("卡繆"),
            outcome: .copiedBecauseInsertionFailed(reason: "沒有輔助使用權限。", needsPermission: true))
        #expect(refused.isProblem)
        #expect(refused.detail == "沒有輔助使用權限。")
        #expect(refused.needsPermission)

        let silent = ResultContent(
            id: 2, recognised: "", result: text(""),
            outcome: .nothingHeard(reason: "幾乎沒有聲音訊號。"))
        #expect(silent.isProblem)
        #expect(!silent.needsPermission)
        #expect(silent.text.isEmpty)
        #expect(silent.summary.isEmpty)
        #expect(silent.heard == nil)
    }

    @Test("a result stays a moment, a problem long enough to read")
    func stays() {
        #expect(ResultPanel.stay(for: .inserted) == 1.5)
        #expect(ResultPanel.stay(for: .nothingHeard(reason: "")) == 4)
    }
}

/// Draws every state of the interface to a folder of PNG files, to be looked at.
///
/// Nothing on screen can be checked by a test, and nothing here tries. This is the
/// nearest thing: `SAYINGTYPE_SNAPSHOTS=/some/folder ./Scripts/test.sh --filter Snapshots`
/// writes the pictures and a person, or an agent, reads them. Without the variable it
/// does nothing, so an ordinary test run opens no windows.
@Suite("Snapshots")
@MainActor
struct SnapshotTests {

    private nonisolated static var folder: URL? {
        ProcessInfo.processInfo.environment["SAYINGTYPE_SNAPSHOTS"].map {
            URL(fileURLWithPath: $0, isDirectory: true)
        }
    }

    /// Draws a view at the size it asks for, or at a given height, and writes it out.
    private func draw<V: View>(
        _ view: V, named name: String, dark: Bool, height: CGFloat? = nil
    ) throws -> NSSize {
        _ = NSApplication.shared
        let appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
        let hosting = NSHostingView(rootView: view)
        hosting.appearance = appearance
        var size = hosting.fittingSize
        if let height { size.height = height }
        hosting.frame = NSRect(origin: .zero, size: size)
        let window = NSWindow(
            contentRect: hosting.frame, styleMask: [.borderless], backing: .buffered,
            defer: false)
        window.appearance = appearance
        window.contentView = hosting
        hosting.layoutSubtreeIfNeeded()
        let rep = try #require(hosting.bitmapImageRepForCachingDisplay(in: hosting.bounds))
        hosting.cacheDisplay(in: hosting.bounds, to: rep)
        let png = try #require(rep.representation(using: .png, properties: [:]))
        if let folder = Self.folder {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            try png.write(
                to: folder.appendingPathComponent("\(name)-\(dark ? "dark" : "light").png"))
        }
        return size
    }

    /// Stands in for the blurred panel background, over something like a desktop.
    private func onPanel<V: View>(_ view: V, radius: CGFloat, dark: Bool) -> some View {
        view
            .background(
                RoundedRectangle(cornerRadius: radius, style: .continuous)
                    .fill(dark ? Color(white: 0.17) : Color(white: 0.95))
            )
            .padding(24)
            .background(dark ? Color(white: 0.32) : Color(white: 0.7))
    }

    private func indicator(_ content: IndicatorContent, _ name: String) throws {
        for dark in [true, false] {
            _ = try draw(
                onPanel(IndicatorView(content: content), radius: content.cornerRadius, dark: dark),
                named: name, dark: dark)
        }
    }

    @Test("the indicator", .enabled(if: SnapshotTests.folder != nil))
    func indicators() throws {
        let level: IndicatorContent.Glyph = .level([0.15, 0.4, 0.9, 0.55, 0.3])
        try indicator(
            IndicatorContent(glyph: level, status: "放開右 ⌘ 結束・Esc 取消"), "1-listening")
        try indicator(
            IndicatorContent(glyph: level, status: "放開右 ⌘ 結束・Esc 取消", words: ""),
            "2-listening-no-words-yet")
        try indicator(
            IndicatorContent(
                glyph: level, status: "放開右 ⌘ 結束・Esc 取消", words: "我昨天讀《奧德賽》和《鼠疫》"),
            "3-listening-one-line")
        let long =
            "我昨天讀《奧德賽》和《鼠疫》，我覺得卡繆對「荒謬」的處理跟《異鄉人》有點不同。"
            + "我在用 Ollama 跑本地模型，也試過 WhisperKit，速度比我想像中快很多"
        try indicator(
            IndicatorContent(
                glyph: level, status: "聽寫中 0:12・再按一次結束・Esc 取消",
                words: LivePreview.ending(of: long, columns: RecordingIndicator.previewColumns)),
            "4-listening-two-lines")
        try indicator(
            IndicatorContent(
                glyph: .working, status: "辨識中…",
                words: LivePreview.ending(of: long, columns: RecordingIndicator.previewColumns)),
            "5-working")
        try indicator(
            IndicatorContent(glyph: .symbol("info.circle.fill", .plain), status: "已取消"),
            "6-notice")
        try indicator(
            IndicatorContent(
                glyph: .symbol("checkmark.circle.fill", .good), status: "已複製到剪貼簿"),
            "7-notice-good")
        try indicator(
            IndicatorContent(
                glyph: .symbol("exclamationmark.triangle.fill", .warning),
                status: "麥克風沒有啟動，請再按一次"),
            "8-notice-warning")
        try indicator(
            IndicatorContent(
                glyph: .symbol("exclamationmark.triangle.fill", .warning),
                status: "引擎無法使用：模型載入逾時。請到設定裡重新選擇模型，或重新啟動 SayingType"),
            "9-notice-long")
    }

    @Test("the result", .enabled(if: SnapshotTests.folder != nil))
    func results() throws {
        let cases: [(String, String, String, ResultPanel.Outcome)] = [
            ("1-inserted", "我昨天讀《奧德賽》和《鼠疫》", "我昨天讀奧德賽跟鼠疫", .inserted),
            ("2-inserted-same", "今天天氣很好。", "今天天氣很好。", .inserted),
            (
                "3-not-inserted", "我昨天讀《奧德賽》和《鼠疫》", "我昨天讀奧德賽跟鼠疫",
                .copiedBecauseInsertionFailed(
                    reason: "沒有輔助使用權限。重新建置過的 app 在 macOS 眼中是新的程式，之前授權過的不算。",
                    needsPermission: true)
            ),
            (
                "4-nothing-heard", "", "",
                .nothingHeard(reason: "錄到 2.1 秒，但幾乎沒有聲音訊號（峰值 0.0010）。可能是輸入裝置選錯，或該裝置靜音。")
            ),
        ]
        for (name, written, heard, outcome) in cases {
            let content = ResultContent(
                id: 1, recognised: heard, result: AnnotatedText(raw: written), outcome: outcome)
            for dark in [true, false] {
                let size = try draw(
                    onPanel(
                        ResultView(content: content, actions: ResultActions()), radius: 16,
                        dark: dark),
                    named: "result-\(name)", dark: dark)
                #expect(size.width == ResultView.width + 48)
            }
        }
    }

    @Test("the settings window", .enabled(if: SnapshotTests.folder != nil))
    func settingsWindow() throws {
        let name = "dev.sayingtype.tests.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        let models = [
            AppSettings.Model(name: "a", title: "Whisper large-v3-turbo・1.5 GB・建議"),
            AppSettings.Model(name: "b", title: "Qwen3-ASR 1.7B・2.5 GB・最快"),
        ]
        let display = InputDevice(
            deviceID: 1, uid: "display", name: "Display Microphone", transport: .usb)
        let headphones = InputDevice(
            deviceID: 2, uid: "headphones", name: "Headphones", transport: .bluetooth)

        let settings = AppSettings(defaults: defaults, models: models, defaultModel: "b")
        settings.chooseMicrophone(display)
        let status = DictationStatus()
        status.state = .ready
        status.triggerHint = "按住右 ⌘ 說話，放開結束"
        for dark in [true, false] {
            _ = try draw(
                SettingsView(
                    settings: settings, status: status, devices: [display, headphones],
                    systemInput: headphones, microphone: .granted, accessibility: .granted,
                    isLive: false),
                named: "settings-1-ready", dark: dark, height: 760)
        }

        // Everything that can be wrong at once: the chosen microphone unplugged, a
        // permission missing, the model still loading, the key not yet watchable.
        status.state = .loading
        status.modelIsInstalled = false
        status.isWaitingForHoldPermission = true
        status.triggerHint = "按 ⌥Space 開始，再按一次結束"
        status.canPreview = false
        _ = try draw(
            SettingsView(
                settings: settings, status: status, devices: [headphones],
                systemInput: headphones, microphone: .granted, accessibility: .denied,
                isLive: false),
            named: "settings-2-troubles", dark: false, height: 860)
    }
}

/// The real panels on the real screen, for a second each.
///
/// The drawings above say what a panel looks like. This says what it does to whoever is
/// typing, which no drawing can: it has to come forward without becoming the window that
/// has the keyboard, or the sentence would be typed into nothing. Off unless
/// `SAYINGTYPE_ONSCREEN` is set, because it puts something in front of the person at the
/// machine. With `SAYINGTYPE_SNAPSHOTS` set as well, each panel is photographed there.
@Suite("On screen", .serialized)
@MainActor
struct OnScreenTests {

    private nonisolated static var isAsked: Bool {
        ProcessInfo.processInfo.environment["SAYINGTYPE_ONSCREEN"] != nil
    }

    private nonisolated static var folder: URL? {
        ProcessInfo.processInfo.environment["SAYINGTYPE_SNAPSHOTS"].map {
            URL(fileURLWithPath: $0, isDirectory: true)
        }
    }

    /// Gives the main thread back for a while, so the window is drawn and the timers
    /// that take a panel away can fire. Running the run loop from here would not do: a
    /// run loop started inside a block from the main queue does not serve that queue.
    private func wait(_ seconds: Double) async throws {
        try await Task.sleep(for: .seconds(seconds))
    }

    private func photograph(window: Int?, as name: String) {
        guard let folder = Self.folder, let window else { return }
        let shot = Process()
        shot.executableURL = URL(fileURLWithPath: "/usr/sbin/screencapture")
        shot.arguments = [
            "-x", "-l", "\(window)", folder.appendingPathComponent("\(name).png").path,
        ]
        let complaint = Pipe()
        shot.standardError = complaint
        guard (try? shot.run()) != nil else { return }
        shot.waitUntilExit()
        // Photographing needs Screen Recording to be allowed for whatever ran the tests.
        // Without it there is no picture, and the checks above still mean what they say.
        if shot.terminationStatus != 0 {
            let said = String(
                decoding: complaint.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
            print(
                "no photograph of \(name): \(said.trimmingCharacters(in: .whitespacesAndNewlines))")
        }
    }

    private func expectAtBottomCentre<V: View>(_ panel: FloatingPanel<V>) throws {
        let frame = try #require(panel.frame)
        let screen = try #require(panel.visibleFrameOfItsScreen)
        #expect(abs(frame.midX - screen.midX) <= 1)
        #expect(frame.minY == screen.minY + 120)
        #expect(frame.width >= IndicatorContent.narrow)
    }

    @Test(
        "the indicator comes forward and the app being typed into stays in front",
        .enabled(if: OnScreenTests.isAsked))
    func indicator() async throws {
        _ = NSApplication.shared
        let front = NSWorkspace.shared.frontmostApplication?.processIdentifier
        let indicator = RecordingIndicator()
        defer { indicator.hide() }

        indicator.show(ending: "放開右 ⌘ 結束", previewing: true)
        for peak: Float in [0.02, 0.2, 0.08, 0.3, 0.05] { indicator.update(peak: peak) }
        indicator.update(preview: "我昨天讀《奧德賽》和《鼠疫》，我覺得卡繆對「荒謬」的處理")
        try await wait(0.6)

        #expect(indicator.panel.isVisible)
        try expectAtBottomCentre(indicator.panel)
        #expect(NSApp.keyWindow == nil)
        #expect(!NSApp.isActive)
        #expect(NSWorkspace.shared.frontmostApplication?.processIdentifier == front)
        photograph(window: indicator.panel.windowNumber, as: "onscreen-indicator")

        // The same panel, narrower, for a notice.
        indicator.show(message: "已取消")
        try await wait(0.4)
        try expectAtBottomCentre(indicator.panel)
        #expect(indicator.panel.frame?.width == IndicatorContent.narrow)
        photograph(window: indicator.panel.windowNumber, as: "onscreen-notice")
    }

    @Test(
        "the result comes forward and the app being typed into stays in front",
        .enabled(if: OnScreenTests.isAsked))
    func result() async throws {
        _ = NSApplication.shared
        let front = NSWorkspace.shared.frontmostApplication?.processIdentifier
        let results = ResultPanel()
        defer { results.hide() }

        results.show(
            recognised: "我昨天讀奧德賽跟鼠疫",
            result: AnnotatedText(raw: "我昨天讀《奧德賽》和《鼠疫》"),
            outcome: .inserted)
        try await wait(0.6)

        #expect(results.panel.isVisible)
        try expectAtBottomCentre(results.panel)
        #expect(NSApp.keyWindow == nil)
        #expect(!NSApp.isActive)
        #expect(NSWorkspace.shared.frontmostApplication?.processIdentifier == front)
        photograph(window: results.panel.windowNumber, as: "onscreen-result")

        // It leaves by itself: a moment for a result that went where it should.
        try await wait(ResultPanel.stay(for: .inserted) + 0.3)
        #expect(!results.panel.isVisible)
    }
}
