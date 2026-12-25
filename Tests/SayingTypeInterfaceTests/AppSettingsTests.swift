import Foundation
import SayingTypeCore
import SayingTypePlatform
import Testing

@testable import SayingTypeInterface

/// A settings store of its own for each test, so nothing here reads or writes what the
/// app keeps for the person running the tests.
@MainActor
private func scratchDefaults() -> UserDefaults {
    let name = "dev.sayingtype.tests.\(UUID().uuidString)"
    let defaults = UserDefaults(suiteName: name)!
    defaults.removePersistentDomain(forName: name)
    return defaults
}

@MainActor
private let offered = [
    AppSettings.Model(name: "first", title: "First"),
    AppSettings.Model(name: "second", title: "Second"),
]

@MainActor
private func settings(_ defaults: UserDefaults) -> AppSettings {
    AppSettings(defaults: defaults, models: offered, defaultModel: "first")
}

@Suite("Settings")
@MainActor
struct AppSettingsTests {

    @Test("a first launch has the defaults")
    func firstLaunch() {
        let fresh = settings(scratchDefaults())
        #expect(fresh.mode == .correct)
        #expect(fresh.profile == "writing")
        #expect(fresh.model == "first")
        #expect(fresh.trigger == .holdRightCommand)
        #expect(fresh.microphoneUID == nil)
        #expect(fresh.showsResults)
        // Words going past while a person is still speaking wait to be asked for too:
        // seeing one come out wrong takes them out of what they were saying.
        #expect(!fresh.showsLivePreview)
        #expect(fresh.playsStartCue)
        #expect(fresh.opensMicrophoneEarly)
        // The one correction that removes something that was said waits to be asked for.
        #expect(!fresh.dropsHesitations)
        // And the full stop at the end is a preference nobody has stated yet.
        #expect(!fresh.dropsFinalFullStop)
        // And so is how a run of digits is written.
        #expect(!fresh.writesDigitsAsFigures)
        #expect(fresh.enabledRules.isEmpty)
        #expect(fresh.indicatorTransparency == AppSettings.usualTransparency)
        #expect(fresh.indicatorPlace == nil)
        #expect(fresh.recordingMinutes == 2)
        // Watching every press of the mouse waits to be asked for.
        #expect(!fresh.startsByMouse)
        #expect(fresh.mouseHoldSeconds == 3)
        // Writing what was dictated to disk waits to be asked for.
        #expect(!fresh.keepsHistory)
    }

    @Test("every setting survives a relaunch")
    func survivesRelaunch() {
        let defaults = scratchDefaults()
        let before = settings(defaults)
        let chord = Trigger.chord(PushToTalkHotkey.Shortcut(keyCode: 96, modifiers: 0))
        before.mode = .raw
        before.profile = "coding"
        before.model = "second"
        before.trigger = chord
        before.showsResults = false
        before.showsLivePreview = true
        before.playsStartCue = false
        before.opensMicrophoneEarly = false
        before.dropsHesitations = true
        before.dropsFinalFullStop = true
        before.writesDigitsAsFigures = true
        before.indicatorTransparency = 0.55
        before.recordingMinutes = 5
        before.startsByMouse = true
        before.mouseHoldSeconds = 5
        before.keepsHistory = true
        before.indicatorPlace = PanelPlace(x: 0.9, y: 0.25)
        before.chooseMicrophone(
            InputDevice(deviceID: 7, uid: "a-microphone", name: "A Microphone", transport: .usb))

        let after = settings(defaults)
        #expect(after.mode == .raw)
        #expect(after.profile == "coding")
        #expect(after.model == "second")
        #expect(after.trigger == chord)
        #expect(!after.showsResults)
        #expect(after.showsLivePreview)
        #expect(!after.playsStartCue)
        #expect(!after.opensMicrophoneEarly)
        #expect(after.dropsHesitations)
        #expect(after.dropsFinalFullStop)
        #expect(after.writesDigitsAsFigures)
        #expect(
            after.enabledRules
                == [Rule.hesitationClause, Rule.finalFullStop, Rule.spokenDigits])
        #expect(after.indicatorTransparency == 0.55)
        #expect(after.recordingMinutes == 5)
        #expect(after.startsByMouse)
        #expect(after.mouseHoldSeconds == 5)
        #expect(after.keepsHistory)
        #expect(after.indicatorPlace == PanelPlace(x: 0.9, y: 0.25))
        #expect(after.microphoneUID == "a-microphone")
        #expect(after.microphoneName == "A Microphone")
    }

    @Test("the indicator is put back by forgetting where it was, and each change is said once")
    func indicatorPutBack() {
        let defaults = scratchDefaults()
        let changing = settings(defaults)
        var heard: [AppSettings.Change] = []
        changing.onChange = { heard.append($0) }

        changing.indicatorTransparency = 0.5
        changing.indicatorTransparency = 0.5
        changing.indicatorPlace = PanelPlace(x: 0.1, y: 0.1)
        changing.indicatorPlace = PanelPlace(x: 0.1, y: 0.1)
        changing.indicatorPlace = nil
        #expect(heard == [.indicatorTransparency, .indicatorPlace, .indicatorPlace])
        #expect(settings(defaults).indicatorPlace == nil)
        #expect(defaults.object(forKey: "indicator.place") == nil)
    }

    @Test("a stored look that would hide the indicator, or makes no sense, is not used")
    func unusableIndicator() {
        let defaults = scratchDefaults()
        defaults.set(1.0, forKey: "indicator.transparency")
        defaults.set([0.5], forKey: "indicator.place")
        #expect(settings(defaults).indicatorTransparency == AppSettings.usualTransparency)
        #expect(settings(defaults).indicatorPlace == nil)
        defaults.set("half", forKey: "indicator.transparency")
        defaults.set(["left", "bottom"], forKey: "indicator.place")
        #expect(settings(defaults).indicatorTransparency == AppSettings.usualTransparency)
        #expect(settings(defaults).indicatorPlace == nil)
    }

    @Test("a stored model that is no longer offered gives way to the default")
    func droppedModel() {
        let defaults = scratchDefaults()
        defaults.set("withdrawn", forKey: "model.name")
        #expect(settings(defaults).model == "first")
    }

    @Test("a stored limit that is not offered gives way to the usual one")
    func unofferedLimit() {
        let defaults = scratchDefaults()
        for stored in [0, 1, 6, 600, -2] as [Any] + ["five"] {
            defaults.set(stored, forKey: "recording.minutes")
            #expect(settings(defaults).recordingMinutes == RecordingLimit.usual, "\(stored)")
        }
    }

    @Test("a stored hold that is not offered gives way to the usual one, and a change is said")
    func unofferedHold() {
        let defaults = scratchDefaults()
        for stored in [0, 1, 6, 30, -3] as [Any] + ["three"] {
            defaults.set(stored, forKey: "mouse.seconds")
            #expect(
                settings(defaults).mouseHoldSeconds == MouseHoldPolicy.usualSeconds, "\(stored)")
        }
        #expect(MouseHoldPolicy.offeredSeconds.contains(MouseHoldPolicy.usualSeconds))
        let changing = settings(scratchDefaults())
        var heard: [AppSettings.Change] = []
        changing.onChange = { heard.append($0) }
        changing.startsByMouse = true
        changing.startsByMouse = true
        changing.mouseHoldSeconds = 2
        #expect(heard == [.mouse, .mouse])
    }

    @Test("the mouse switch says what it watches while off, and how to begin and end while on")
    func mouseNote() {
        let off = SettingsView.mouseNote(on: false, seconds: 3, sounds: true)
        #expect(off.contains("哪個滑鼠鍵"))
        #expect(off.contains("不記錄位置"))
        let on = SettingsView.mouseNote(on: true, seconds: 4, sounds: true)
        #expect(on.contains("4 秒"))
        #expect(on.contains("響一聲"))
        #expect(on.contains("中鍵點兩下"))
        #expect(on.contains("點一下指示器"))
        #expect(on.contains("Esc 取消"))
        #expect(on.contains("拖曳"))
        // It begins with the button down, and says what a move after that does.
        #expect(on.contains("不必等放開"))
        #expect(on.contains("先放開再移動"))
        #expect(on.contains("⌘Z"))
        // No sound is promised that the settings have switched off.
        #expect(!SettingsView.mouseNote(on: true, seconds: 3, sounds: false).contains("響"))
    }

    @Test("the keeping switch says what it does, its limits, and what switching it off leaves")
    func keepingNote() {
        let off = SettingsView.keepingNote(on: false, kept: 0)
        #expect(off.contains("存在這台 Mac 上"))
        #expect(off.contains("由你決定"))
        #expect(!off.contains("之前保留"))
        #expect(SettingsView.keepingNote(on: false, kept: 12).contains("之前保留的 12 句還在"))
        let on = SettingsView.keepingNote(on: true, kept: 12)
        #expect(on.contains("20,000 句或 50 MB"))
        #expect(on.contains("已經保留的不會刪除"))
        #expect(on.contains("只清空列表"))
        #expect(
            SettingsView.keptLine(HistoryStore.Summary(sentences: 3, bytes: 2_048))
                .hasPrefix("3 句・"))
    }

    @Test("a stored mode that is not offered gives way to Correct")
    func polishIsNotOffered() {
        let defaults = scratchDefaults()
        defaults.set("polish", forKey: "mode")
        #expect(settings(defaults).mode == .correct)
        defaults.set("nonsense", forKey: "mode")
        #expect(settings(defaults).mode == .correct)
    }

    @Test("a stored profile that does not exist gives way to writing")
    func unknownProfile() {
        let defaults = scratchDefaults()
        defaults.set("poetry", forKey: "profile")
        #expect(settings(defaults).profile == "writing")
    }

    /// An earlier build stored the fallback chord without anybody having chosen it.
    @Test("a chord nobody chose is not a choice")
    func chordWithoutAKind() {
        let defaults = scratchDefaults()
        defaults.set(49, forKey: "shortcut.keyCode")
        defaults.set(2048, forKey: "shortcut.modifiers")
        #expect(settings(defaults).trigger == .holdRightCommand)
    }

    @Test("going back to the system's microphone forgets the chosen one")
    func followsTheSystemAgain() {
        let defaults = scratchDefaults()
        let chosen = settings(defaults)
        chosen.chooseMicrophone(
            InputDevice(deviceID: 7, uid: "a-microphone", name: "A Microphone", transport: .usb))
        chosen.chooseMicrophone(nil)

        #expect(chosen.microphoneUID == nil)
        #expect(chosen.microphoneName == nil)
        #expect(settings(defaults).microphoneUID == nil)
        #expect(defaults.object(forKey: "microphone.uid") == nil)
    }

    @Test("a change is announced once, and setting the same value is not a change")
    func announcesChanges() {
        let changing = settings(scratchDefaults())
        var heard: [AppSettings.Change] = []
        changing.onChange = { heard.append($0) }
        let microphone = InputDevice(
            deviceID: 7, uid: "a-microphone", name: "A Microphone", transport: .usb)

        changing.model = "second"
        changing.model = "second"
        changing.mode = .raw
        changing.mode = .raw
        changing.profile = "chat"
        changing.trigger = .holdRightCommand
        changing.chooseMicrophone(microphone)
        changing.chooseMicrophone(microphone)
        changing.showsLivePreview = true
        changing.showsResults = true
        changing.dropsHesitations = true
        changing.dropsHesitations = true

        #expect(heard == [.model, .mode, .profile, .microphone, .display, .rules])
    }

    @Test("each rule that waits to be asked for is asked for by its own switch")
    func rulesAskedFor() {
        let defaults = scratchDefaults()
        let changing = settings(defaults)
        var heard: [AppSettings.Change] = []
        changing.onChange = { heard.append($0) }

        changing.dropsFinalFullStop = true
        changing.dropsFinalFullStop = true
        #expect(changing.enabledRules == [Rule.finalFullStop])
        // The pipeline is built again, once, and nothing else is.
        #expect(heard == [.rules])

        changing.dropsHesitations = true
        #expect(changing.enabledRules == [Rule.hesitationClause, Rule.finalFullStop])
        changing.dropsFinalFullStop = false
        #expect(changing.enabledRules == [Rule.hesitationClause])
        #expect(heard == [.rules, .rules, .rules])

        changing.writesDigitsAsFigures = true
        changing.writesDigitsAsFigures = true
        #expect(changing.enabledRules == [Rule.hesitationClause, Rule.spokenDigits])
        #expect(heard == [.rules, .rules, .rules, .rules])
    }

    @Test("the digits switch says what it leaves alone, and that it does nothing in Raw")
    func digitsNote() {
        let off = SettingsView.digitsNote(on: false, mode: .correct)
        let on = SettingsView.digitsNote(on: true, mode: .correct)
        #expect(off != on)
        // What it writes, by an example, in both.
        #expect(off.contains("2026"))
        #expect(on.contains("2003"))
        // And what it does not: quantities, short runs, a person's own terms.
        #expect(on.contains("二十三"))
        #expect(on.contains("一零一"))
        // By the word the rest of the window uses for it.
        #expect(on.contains("字典"))
        #expect(!on.contains("詞典"))
        #expect(SettingsView.digitsNote(on: true, mode: .raw).contains("原樣"))
        #expect(
            SettingsView.digitsNote(on: true, mode: .raw)
                == SettingsView.digitsNote(on: false, mode: .raw))
    }

    @Test("the full stop switch says what it leaves alone, and that it does nothing in Raw")
    func fullStopNote() {
        let off = SettingsView.fullStopNote(on: false, mode: .correct)
        let on = SettingsView.fullStopNote(on: true, mode: .correct)
        #expect(off != on)
        #expect(on.contains("問號"))
        #expect(SettingsView.fullStopNote(on: true, mode: .raw).contains("原樣"))
        #expect(
            SettingsView.fullStopNote(on: true, mode: .raw)
                == SettingsView.fullStopNote(on: false, mode: .raw))
    }

    @Test("the preview switch says what it offers while off, and when an engine cannot")
    func previewNote() throws {
        // Off, whatever the engine: what switching it on would show, and that what is
        // typed does not depend on it.
        let off = try #require(SettingsView.previewNote(on: false, engineCan: true))
        #expect(off.contains("打進去的內容不受影響"))
        #expect(SettingsView.previewNote(on: false, engineCan: false) == off)
        // On and working needs no words. On with an engine too slow for it says so.
        #expect(SettingsView.previewNote(on: true, engineCan: true) == nil)
        let slow = try #require(SettingsView.previewNote(on: true, engineCan: false))
        #expect(slow.contains("不夠快"))
    }

    @Test("the hesitation switch says what it does, and that it does nothing in Raw")
    func hesitationNote() {
        let off = SettingsView.hesitationNote(on: false, mode: .correct)
        let on = SettingsView.hesitationNote(on: true, mode: .correct)
        #expect(off != on)
        #expect(on.contains("歷史記錄"))
        #expect(SettingsView.hesitationNote(on: true, mode: .raw).contains("原樣"))
        #expect(
            SettingsView.hesitationNote(on: true, mode: .raw)
                == SettingsView.hesitationNote(on: false, mode: .raw))
    }
}
