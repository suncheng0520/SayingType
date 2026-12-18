import AppKit
import SayingTypeCore
import SayingTypePlatform

// A menu-bar-only application. There is no main window and no Dock icon; LSUIElement in the
// bundle's Info.plist is what makes that official, and `.accessory` is what makes it true
// when the executable is run directly during development.
//
// AppKit rather than SwiftUI, for two reasons that are recorded in docs/measurements.md.
// When this was written the toolchain was the Command Line Tools, which ship no
// SwiftUIMacros plugin, so `@State` did not compile. That reason ended on 2026-12-16, when
// Xcode was installed, and the interface is due to move. The second reason does not end: the
// recording indicator must never take focus, because taking focus would move the insertion
// point away from the application the user was typing into, which AppKit lets us state
// directly with a non-activating panel.

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private var statusItem: NSStatusItem?
    private var permissionTimer: Timer?

    /// Whether the app can actually put text at the cursor.
    ///
    /// Polled rather than read once, because the grant arrives while the app is already
    /// running: macOS cannot grant Accessibility in place, so the answer always changes
    /// underneath a process that has already started. AXIsProcessTrusted is a cheap call.
    private var canType: Bool { Permissions.state(of: .accessibility) == .granted }
    private var canHear: Bool { Permissions.state(of: .microphone) == .granted }
    private var isReady: Bool { canType && canHear }
    private var mode: Mode = .correct
    private var profile = "writing"
    private let dictation = DictationController()

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.accessory)
        installStatusItem()

        dictation.onStateChange = { [weak self] _ in self?.refreshMenu() }
        dictation.mode = mode
        dictation.profile = profile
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

    private func installStatusItem() {
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        item.button?.title = "聽"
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
                let title = ok ? "聽" : "聽⚠"
                guard button.title != title else { return }
                button.title = title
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
            let warning = NSMenuItem(
                title: "⚠ 沒有麥克風權限 — 點此開啟設定",
                action: #selector(openMicrophoneSettings),
                keyEquivalent: ""
            )
            warning.target = self
            menu.addItem(warning)
        }
        if !canType {
            let warning = NSMenuItem(
                title: "⚠ 沒有輔助使用權限 — 點此開啟設定",
                action: #selector(openAccessibilitySettings),
                keyEquivalent: ""
            )
            warning.target = self
            menu.addItem(warning)
        }
        if !isReady { menu.addItem(.separator()) }

        let status = NSMenuItem(title: statusLine, action: nil, keyEquivalent: "")
        status.isEnabled = false
        menu.addItem(status)
        menu.addItem(.separator())

        // Works today and needs no permissions, so the skeleton is something you can
        // actually verify rather than an empty shell. Push-to-talk replaces this as the
        // primary path once audio capture and the hotkey land.
        let correct = NSMenuItem(
            title: "Correct Clipboard",
            action: #selector(correctClipboard),
            keyEquivalent: "c"
        )
        correct.keyEquivalentModifierMask = [.command, .shift]
        correct.target = self
        menu.addItem(correct)
        menu.addItem(.separator())

        let modeItem = NSMenuItem(title: "Mode", action: nil, keyEquivalent: "")
        let modeMenu = NSMenu()
        for candidate in Mode.allCases {
            let entry = NSMenuItem(
                title: candidate.rawValue.capitalized,
                action: #selector(selectMode(_:)),
                keyEquivalent: ""
            )
            entry.target = self
            entry.representedObject = candidate.rawValue
            entry.state = candidate == mode ? .on : .off
            modeMenu.addItem(entry)
        }
        modeItem.submenu = modeMenu
        menu.addItem(modeItem)

        let profileItem = NSMenuItem(title: "Profile", action: nil, keyEquivalent: "")
        let profileMenu = NSMenu()
        for candidate in ["default", "writing", "coding", "chat"] {
            let entry = NSMenuItem(
                title: candidate.capitalized,
                action: #selector(selectProfile(_:)),
                keyEquivalent: ""
            )
            entry.target = self
            entry.representedObject = candidate
            entry.state = candidate == profile ? .on : .off
            profileMenu.addItem(entry)
        }
        profileItem.submenu = profileMenu
        menu.addItem(profileItem)

        // The model submenu had a handler and no menu to call it, so the engine could not in
        // fact be changed from the interface.
        let modelItem = NSMenuItem(title: "Model", action: nil, keyEquivalent: "")
        let modelMenu = NSMenu()
        for option in DictationController.offeredModels {
            let entry = NSMenuItem(
                title: option.title,
                action: #selector(selectModel(_:)),
                keyEquivalent: ""
            )
            entry.target = self
            entry.representedObject = option.name
            entry.state = option.name == dictation.model ? .on : .off
            modelMenu.addItem(entry)
        }
        modelItem.submenu = modelMenu
        menu.addItem(modelItem)

        let shortcutItem = NSMenuItem(title: "快捷鍵", action: nil, keyEquivalent: "")
        let shortcutMenu = NSMenu()
        for option in DictationController.offeredTriggers {
            let entry = NSMenuItem(
                title: option.title,
                action: #selector(selectShortcut(_:)),
                keyEquivalent: ""
            )
            entry.target = self
            entry.representedObject = option.trigger
            entry.state = dictation.trigger == option.trigger ? .on : .off
            shortcutMenu.addItem(entry)
        }
        shortcutItem.submenu = shortcutMenu
        menu.addItem(shortcutItem)

        let lastResult = NSMenuItem(
            title: "Show Last Result",
            action: #selector(showLastResult),
            keyEquivalent: "l"
        )
        lastResult.keyEquivalentModifierMask = [.command, .shift]
        lastResult.target = self
        lastResult.isEnabled = dictation.hasLastResult
        menu.addItem(lastResult)

        menu.addItem(historyItem())

        let showResults = NSMenuItem(
            title: "Show What Was Dictated",
            action: #selector(toggleResults),
            keyEquivalent: ""
        )
        showResults.target = self
        showResults.state = dictation.showsResults ? .on : .off
        menu.addItem(showResults)

        // Said plainly when the chosen engine cannot do it, so that a tick beside a
        // setting that does nothing is never what the menu shows.
        let livePreview = NSMenuItem(
            title: dictation.canPreview || dictation.state == .loading
                ? "Show Words While Speaking"
                : "Show Words While Speaking (not with this model)",
            action: #selector(toggleLivePreview),
            keyEquivalent: ""
        )
        livePreview.target = self
        livePreview.state = dictation.showsLivePreview ? .on : .off
        menu.addItem(livePreview)

        let permissions = NSMenuItem(
            title: "Permissions…",
            action: #selector(showPermissions),
            keyEquivalent: ""
        )
        permissions.target = self
        menu.addItem(permissions)

        menu.addItem(.separator())
        let quit = NSMenuItem(
            title: "Quit",
            action: #selector(NSApplication.terminate(_:)),
            keyEquivalent: "q"
        )
        menu.addItem(quit)
        return menu
    }

    private var statusLine: String {
        let activity =
            switch dictation.state {
            case .loading: "loading the model"
            case .ready: dictation.triggerHint
            case .recording: "listening"
            case .thinking: "transcribing"
            case .failed(let reason): reason
            }
        return "\(mode.rawValue.capitalized) · \(profile.capitalized) · \(activity)"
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

    private func refreshMenu() {
        statusItem?.menu = buildMenu()
    }

    @objc private func selectMode(_ sender: NSMenuItem) {
        guard let raw = sender.representedObject as? String,
            let chosen = Mode(rawValue: raw)
        else { return }
        mode = chosen
        dictation.mode = chosen
        refreshMenu()
    }

    @objc private func selectProfile(_ sender: NSMenuItem) {
        guard let chosen = sender.representedObject as? String else { return }
        profile = chosen
        dictation.profile = chosen
        refreshMenu()
    }

    @objc private func selectShortcut(_ sender: NSMenuItem) {
        guard let chosen = sender.representedObject as? DictationController.Trigger else {
            return
        }
        dictation.trigger = chosen
        refreshMenu()
    }

    @objc private func selectModel(_ sender: NSMenuItem) {
        guard let name = sender.representedObject as? String else { return }
        dictation.model = name
        refreshMenu()
    }

    @objc private func showLastResult() {
        dictation.showLastResult()
    }

    /// What was dictated since launch, each line copying its sentence when chosen.
    ///
    /// This is where a sentence that did not reach the cursor is fetched from, now that
    /// the panel showing each result leaves after a moment.
    private func historyItem() -> NSMenuItem {
        let item = NSMenuItem(title: "History", action: nil, keyEquivalent: "")
        let submenu = NSMenu()
        let entries = dictation.history.entries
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
                let line = NSMenuItem(
                    title: "\(clock.string(from: entry.date))  "
                        + (entry.reachedCursor ? "" : "⚠ 未輸入  ")
                        + DictationHistory.beginning(of: entry.text, columns: 48),
                    action: #selector(copyFromHistory(_:)),
                    keyEquivalent: ""
                )
                line.target = self
                line.representedObject = entry.id
                line.toolTip = entry.text
                submenu.addItem(line)
            }
            submenu.addItem(.separator())
            let clear = NSMenuItem(
                title: "清除歷史記錄", action: #selector(clearHistory), keyEquivalent: "")
            clear.target = self
            submenu.addItem(clear)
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

    @objc private func toggleResults() {
        dictation.showsResults.toggle()
        refreshMenu()
    }

    @objc private func toggleLivePreview() {
        dictation.showsLivePreview.toggle()
        refreshMenu()
    }

    @objc private func showPermissions() {
        let missing = Permissions.missing
        let alert = NSAlert()
        if missing.isEmpty {
            alert.messageText = "All set"
            alert.informativeText = Permissions.report()
        } else {
            alert.messageText = "SayingType needs \(missing.count) more permission(s)"
            alert.informativeText =
                missing.map { "\($0.title): \($0.consequence)" }.joined(separator: "\n\n")
            alert.addButton(withTitle: "Open Settings")
            alert.addButton(withTitle: "Later")
        }
        NSApp.activate(ignoringOtherApps: true)
        if alert.runModal() == .alertFirstButtonReturn, let first = missing.first {
            Permissions.openSettings(for: first)
        }
    }

    @objc private func correctClipboard() {
        let pasteboard = NSPasteboard.general
        guard let input = pasteboard.string(forType: .string), !input.isEmpty else {
            notify("Clipboard is empty", "Copy some text first.")
            return
        }
        do {
            let pipeline = try Configuration.loadPipeline(mode: mode, profile: profile)
            let result = try pipeline.run(input)
            pasteboard.clearContents()
            pasteboard.setString(result.rendered, forType: .string)
            let changes = result.segments.filter(\.isChange).count
            notify(
                changes == 0 ? "Nothing to change" : "Corrected \(changes) span(s)",
                result.rendered
            )
        } catch {
            notify("Could not correct", "\(error)")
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
    static func loadPipeline(mode: Mode, profile: String) throws -> Pipeline {
        try Pipeline.load(
            mode: mode,
            profile: profile,
            dictionaries: [],
            dictionaryDirectory: directory(named: "dictionary"),
            ruleDirectory: directory(named: "rules"),
            userDictionaryDirectory: UserLocations.dictionaryDirectory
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

let delegate = AppDelegate()
let application = NSApplication.shared
application.delegate = delegate
application.run()
