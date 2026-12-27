import AppKit
import SayingTypeCommands
import SayingTypeCore
import SayingTypeInterface
import SayingTypePlatform

// A menu-bar-only application. There is no main window and no Dock icon; LSUIElement in the
// bundle's Info.plist is what makes that official, and `.accessory` is what makes it true
// when the executable is run directly during development.
//
// The menu is AppKit and what it opens is SwiftUI, in SayingTypeInterface. The menu holds
// what is wanted in passing: how to dictate, what was said, and the way to the settings.
// Everything that is chosen once and left lives in the settings window.

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private var statusItem: NSStatusItem?
    /// Whether the menu bar is showing the mark alone, with no warning beside it.
    private var statusShowsReady = true
    private var permissionTimer: Timer?

    /// Whether the app can actually put text at the cursor.
    ///
    /// Polled rather than read once, because the grant arrives while the app is already
    /// running: macOS cannot grant Accessibility in place, so the answer always changes
    /// underneath a process that has already started. AXIsProcessTrusted is a cheap call.
    private var canType: Bool { Permissions.state(of: .accessibility) == .granted }
    private var canHear: Bool { Permissions.state(of: .microphone) == .granted }
    private var isReady: Bool { canType && canHear }

    private let settings = AppSettings(
        models: DictationController.offeredModels,
        defaultModel: DictationController.defaultModel
    )
    private lazy var dictation = DictationController(settings: settings)
    private lazy var settingsWindow = SettingsWindow(
        settings: settings, status: dictation.status,
        showIndicator: { [weak self] in self?.dictation.showIndicatorSample() },
        deleteKeptHistory: { [weak self] in self?.dictation.deleteKeptHistory() })
    private lazy var historyWindow = HistoryWindow(model: dictation.historyModel)

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.accessory)
        NSApp.mainMenu = Self.keyEquivalents()
        installStatusItem()

        dictation.onStateChange = { [weak self] _ in self?.refreshMenu() }
        dictation.start()

        // Accessibility cannot be granted in place: the system shows a prompt that sends the
        // user to Settings, and the answer only arrives on a later launch. Asking at launch
        // means they meet it once, rather than the first time dictation silently does
        // nothing.
        // The microphone is asked for separately and first. Unlike Accessibility it can be
        // granted in place, and unlike Accessibility its absence is invisible: the audio tap
        // installs, the level meter sits at zero, and the recogniser is handed silence, so
        // the whole thing looks like a recognition failure rather than a missing permission.
        if Permissions.state(of: .microphone) == .notDetermined {
            Task { _ = await Permissions.requestMicrophone() }
        }

        if Permissions.state(of: .accessibility) != .granted {
            Permissions.requestAccessibility()
        }
    }

    func applicationWillTerminate(_ notification: Notification) {
        dictation.stop()
    }

    /// Opening the app again while it is running shows its settings.
    ///
    /// Somebody who double-clicks an app that lives in the menu bar otherwise sees nothing
    /// happen at all, and the settings are what they were most likely looking for.
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows: Bool) -> Bool {
        settingsWindow.show()
        return false
    }

    /// A menu bar that is never seen, for the keys a window expects to work.
    ///
    /// An app without a Dock icon shows no menu bar of its own, but while one of its
    /// windows is in front its main menu is still where key presses are looked up. Without
    /// this, Command-W does nothing in the settings window. And without its second menu,
    /// Command-C and Command-V did nothing but sound the alert in the history window,
    /// where a word is copied out of a sentence and into the box that teaches it.
    private static func keyEquivalents() -> NSMenu {
        let bar = NSMenu()
        let item = NSMenuItem()
        let menu = NSMenu(title: "SayingType")
        menu.addItem(
            withTitle: "關閉視窗", action: #selector(NSWindow.performClose(_:)),
            keyEquivalent: "w")
        menu.addItem(
            withTitle: "結束 SayingType", action: #selector(NSApplication.terminate(_:)),
            keyEquivalent: "q")
        item.submenu = menu
        bar.addItem(item)

        // What a text field and selected text answer to. Each goes to whatever has the
        // keyboard, and is ignored there when it means nothing.
        let editItem = NSMenuItem()
        let edit = NSMenu(title: "編輯")
        edit.addItem(withTitle: "還原", action: Selector(("undo:")), keyEquivalent: "z")
        let redo = edit.addItem(
            withTitle: "重做", action: Selector(("redo:")), keyEquivalent: "z")
        redo.keyEquivalentModifierMask = [.command, .shift]
        edit.addItem(.separator())
        edit.addItem(withTitle: "剪下", action: #selector(NSText.cut(_:)), keyEquivalent: "x")
        edit.addItem(withTitle: "拷貝", action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        edit.addItem(withTitle: "貼上", action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        edit.addItem(
            withTitle: "全選", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
        editItem.submenu = edit
        bar.addItem(editItem)
        return bar
    }

    /// What the menu bar shows: the logo's mark, and a warning sign beside it while a
    /// permission is missing.
    ///
    /// It was the character 聽 until 2026-12-27, and is again if the mark cannot be drawn,
    /// because the item is the app's only door and must never be empty.
    private func show(ready: Bool, on button: NSStatusBarButton) {
        if let mark = MenuBarMark.image() {
            button.image = mark
            button.title = ready ? "" : "⚠"
            button.imagePosition = ready ? .imageOnly : .imageLeading
        } else {
            button.image = nil
            button.title = ready ? "聽" : "聽⚠"
        }
        statusShowsReady = ready
    }

    private func installStatusItem() {
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        if let button = item.button { show(ready: true, on: button) }
        item.button?.toolTip = "SayingType"
        item.menu = buildMenu()
        statusItem = item
        // The one piece of state worth showing without a click. Without Accessibility the
        // app looks like it is working right up until the text goes to the clipboard
        // instead of the cursor, so the menu bar says so continuously.
        permissionTimer = Timer.scheduledTimer(withTimeInterval: 2, repeats: true) {
            [weak self] _ in
            MainActor.assumeIsolated {
                guard let self, let button = self.statusItem?.button else { return }
                let ok = self.isReady
                guard self.statusShowsReady != ok else { return }
                self.show(ready: ok, on: button)
                button.toolTip =
                    ok
                    ? "SayingType"
                    : self.canHear
                        ? "SayingType：沒有輔助使用權限，文字會改走剪貼簿"
                        : "SayingType：沒有麥克風權限，錄到的會是靜音"
                self.refreshMenu()
            }
        }
    }

    private func buildMenu() -> NSMenu {
        let menu = NSMenu()

        if !canHear {
            menu.addItem(
                item("⚠ 沒有麥克風權限 — 點此開啟設定", #selector(openMicrophoneSettings)))
        }
        if !canType {
            menu.addItem(
                item("⚠ 沒有輔助使用權限 — 點此開啟設定", #selector(openAccessibilitySettings)))
        }
        let problems = dictation.status.personalFileProblems
        if !problems.isEmpty {
            menu.addItem(
                item("⚠ 有個人字典或規則檔讀不進來，已略過 — 點此查看", #selector(showPersonalFileProblems)))
        }
        if !isReady || !problems.isEmpty { menu.addItem(.separator()) }

        let status = NSMenuItem(title: statusLine, action: nil, keyEquivalent: "")
        status.isEnabled = false
        menu.addItem(status)
        menu.addItem(.separator())

        menu.addItem(historyItem())
        let lastResult = item("顯示上一句的結果", #selector(showLastResult), key: "l")
        lastResult.keyEquivalentModifierMask = [.command, .shift]
        lastResult.isEnabled = dictation.hasLastResult
        menu.addItem(lastResult)

        // Needs no microphone and no permission: whatever is on the clipboard goes
        // through the dictionary and the rules and comes back.
        let correct = item("校正剪貼簿裡的文字", #selector(correctClipboard), key: "c")
        correct.keyEquivalentModifierMask = [.command, .shift]
        menu.addItem(correct)
        menu.addItem(.separator())

        menu.addItem(item("設定…", #selector(showSettings), key: ","))
        menu.addItem(.separator())
        menu.addItem(
            NSMenuItem(
                title: "結束 SayingType",
                action: #selector(NSApplication.terminate(_:)),
                keyEquivalent: "q"
            ))
        return menu
    }

    private func item(_ title: String, _ action: Selector, key: String = "") -> NSMenuItem {
        let item = NSMenuItem(title: title, action: action, keyEquivalent: key)
        item.target = self
        return item
    }

    private var statusLine: String {
        switch dictation.state {
        case .loading: "正在載入語音模型…"
        case .ready: dictation.triggerHint
        case .recording: "聽寫中"
        case .thinking: "辨識中"
        case .failed(let reason): "無法使用：\(reason.prefix(60))"
        }
    }

    @objc private func openMicrophoneSettings() {
        Task {
            _ = await Permissions.requestMicrophone()
            Permissions.openSettings(for: .microphone)
        }
    }

    @objc private func openAccessibilitySettings() {
        // Asking first matters: a process that has never requested Accessibility does not
        // appear in the System Settings list at all, so opening the pane would show the
        // person a list that does not contain the app they are looking for.
        Permissions.requestAccessibility()
        Permissions.openSettings(for: .accessibility)
    }

    @objc private func showPersonalFileProblems() {
        notify(
            "有個人字典或規則檔讀不進來",
            dictation.status.personalFileProblems.joined(separator: "\n")
                + "\n\n這些檔案已略過，其餘照常運作。修好存檔後，下一句就會重新讀取，不用重新啟動。")
    }

    private func refreshMenu() {
        statusItem?.menu = buildMenu()
    }

    @objc private func showSettings() {
        settingsWindow.show()
    }

    @objc private func showHistory() {
        historyWindow.show()
    }

    @objc private func showLastResult() {
        dictation.showLastResult()
    }

    /// What was dictated since launch, each line copying its sentence when chosen.
    ///
    /// This is where a sentence that did not reach the cursor is fetched from, now that
    /// the panel showing each result leaves after a moment.
    private func historyItem() -> NSMenuItem {
        let item = NSMenuItem(title: "歷史記錄", action: nil, keyEquivalent: "")
        let submenu = NSMenu()
        // The menu is for fetching a sentence back. The window has all of them, what was
        // done to each, and a way to teach a word.
        let window = self.item("開啟歷史記錄視窗…", #selector(showHistory), key: "y")
        window.keyEquivalentModifierMask = [.command, .shift]
        submenu.addItem(window)
        submenu.addItem(.separator())
        let entries = Array(dictation.history.entries.prefix(DictationHistory.menuLength))
        if entries.isEmpty {
            let empty = NSMenuItem(title: "還沒有聽寫過", action: nil, keyEquivalent: "")
            empty.isEnabled = false
            submenu.addItem(empty)
        } else {
            let hint = NSMenuItem(title: "點一下複製", action: nil, keyEquivalent: "")
            hint.isEnabled = false
            submenu.addItem(hint)
            let clock = DateFormatter()
            clock.dateFormat = "HH:mm"
            for entry in entries {
                // Marked when it went to the clipboard and not to the cursor, since those
                // are the ones somebody comes here looking for.
                let line = self.item(
                    "\(clock.string(from: entry.date))  "
                        + (entry.reachedCursor ? "" : "⚠ 未輸入  ")
                        + DictationHistory.beginning(of: entry.text, columns: 48),
                    #selector(copyFromHistory(_:)))
                line.representedObject = entry.id
                line.toolTip = entry.text
                submenu.addItem(line)
            }
            submenu.addItem(.separator())
            submenu.addItem(self.item("清除歷史記錄", #selector(clearHistory)))
        }
        item.submenu = submenu
        return item
    }

    @objc private func copyFromHistory(_ sender: NSMenuItem) {
        guard let id = sender.representedObject as? Int else { return }
        dictation.copyFromHistory(id: id)
    }

    @objc private func clearHistory() {
        dictation.clearHistory()
    }

    @objc private func correctClipboard() {
        let pasteboard = NSPasteboard.general
        guard let input = pasteboard.string(forType: .string), !input.isEmpty else {
            notify("剪貼簿是空的", "先複製一段文字。")
            return
        }
        do {
            let pipeline = try Configuration.loadPipeline(
                mode: settings.mode, profile: settings.profile,
                enabledRules: settings.enabledRules)
            let result = try pipeline.run(input)
            pasteboard.clearContents()
            pasteboard.setString(result.rendered, forType: .string)
            let changes = result.segments.filter(\.isChange).count
            notify(
                changes == 0 ? "沒有需要修正的地方" : "修正了 \(changes) 處，已放回剪貼簿",
                result.rendered
            )
        } catch {
            notify("無法校正", "\(error)")
        }
    }

    private func notify(_ title: String, _ body: String) {
        let alert = NSAlert()
        alert.messageText = title
        alert.informativeText = String(body.prefix(400))
        alert.alertStyle = .informational
        // The app is an accessory, so it has to ask for the foreground before showing an
        // alert or the panel appears behind whatever the user is looking at.
        NSApp.activate(ignoringOtherApps: true)
        alert.runModal()
    }
}

/// Finds the dictionary and rule directories.
///
/// Inside a packaged app they live in the bundle's Resources. During development the
/// executable runs straight out of `.build`, so the repository copies are used instead.
/// A person's own dictionaries in Application Support are merged on top of either.
enum Configuration {
    static func loadPipeline(
        mode: Mode, profile: String, enabledRules: [String] = []
    ) throws -> Pipeline {
        try Pipeline.load(
            mode: mode,
            profile: profile,
            dictionaries: [],
            dictionaryDirectory: directory(named: "dictionary"),
            ruleDirectory: directory(named: "rules"),
            userDictionaryDirectory: UserLocations.dictionaryDirectory,
            userRuleDirectory: UserLocations.rulesDirectory,
            enabledRules: enabledRules
        )
    }

    static func directory(named name: String) -> URL {
        if let bundled = Bundle.main.resourceURL?.appendingPathComponent(name),
            FileManager.default.fileExists(atPath: bundled.path)
        {
            return bundled
        }
        var candidate = URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
        for _ in 0..<6 {
            let target = candidate.appendingPathComponent(name)
            if FileManager.default.fileExists(atPath: target.path) { return target }
            candidate = candidate.deletingLastPathComponent()
        }
        return URL(fileURLWithPath: name)
    }
}

// Started with `--command`, this is not the app: no menu, no key, no microphone. It runs
// one command that reads a recording and ends. It is here because the system's recogniser
// answers an application and not a bare executable, so `sayingtype bench` could never
// score it; `FileCommands` says which commands and why only those.
if let arguments = FileCommands.arguments(inLaunch: CommandLine.arguments) {
    Task.detached {
        await FileCommands.main(arguments)
        exit(0)
    }
    // The system's recogniser answers on the main queue, so the main queue is served.
    dispatchMain()
}

let delegate = AppDelegate()
let application = NSApplication.shared
application.delegate = delegate
application.run()
