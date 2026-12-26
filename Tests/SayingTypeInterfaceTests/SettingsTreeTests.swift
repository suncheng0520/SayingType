import AppKit
import SayingTypeCore
import SayingTypePlatform
import SwiftUI
import Testing

@testable import SayingTypeInterface

/// The settings window as it is handed to a screen reader, read inside this process.
///
/// Nothing here presses a key or moves the pointer. A mark is pressed by calling the
/// method a screen reader's press ends in, on a view in a window that is never shown.
///
/// **How the tree is got is not documented to work.** SwiftUI builds what it tells an
/// assistive application only once one is listening. The one way found to make it do so
/// from inside is the attribute a screen reader sets on an application,
/// `AXEnhancedUserInterface`, set through the informal method AppKit deprecated in
/// macOS 10.10 and called here by name so that the build has no warning. The attribute is
/// put back as soon as the tree has been read. If a later system stops answering, these
/// tests are skipped and say so: they do not pass.
@MainActor
enum SettingsTree {
    struct Element {
        let role: String
        let label: String
        let value: String
        let isEnabled: Bool
        fileprivate let object: NSObject

        /// What a screen reader's press does. False when the element takes no press.
        @MainActor
        func press() -> Bool {
            let selector = NSSelectorFromString("accessibilityPerformPress")
            guard object.responds(to: selector) else { return false }
            typealias Press = @convention(c) (AnyObject, Selector) -> Bool
            return unsafeBitCast(object.method(for: selector), to: Press.self)(object, selector)
        }
    }

    /// A view in a window that is never shown, whose tree can be read again after
    /// something in it has changed.
    @MainActor
    final class Shown {
        private let hosting: NSView
        private let window: NSWindow

        init<Content: View>(_ view: Content, height: CGFloat = 1_400) {
            _ = NSApplication.shared
            let hosting = NSHostingView(rootView: view)
            hosting.frame = NSRect(x: 0, y: 0, width: 520, height: height)
            window = NSWindow(
                contentRect: hosting.frame, styleMask: [.borderless], backing: .buffered,
                defer: false)
            window.isReleasedWhenClosed = false
            window.contentView = hosting
            self.hosting = hosting
        }

        /// Everything in the view, in the order a screen reader walks it.
        func elements() -> [Element] {
            SettingsTree.listening {
                hosting.layoutSubtreeIfNeeded()
                return SettingsTree.walk(hosting, depth: 0).dropFirst().map { $0 }
            }
        }

        func buttons(_ label: String) -> [Element] {
            elements().filter { $0.role == "AXButton" && $0.label == label }
        }

        func switches(_ label: String) -> [Element] {
            elements().filter { $0.role == "AXCheckBox" && $0.label == label }
        }

        /// Where the words are, among everything in the view. Nil when they are not shown.
        func place(ofText words: String) -> Int? {
            elements().firstIndex { $0.role == "AXStaticText" && $0.value == words }
        }
    }

    /// Whether this system hands a SwiftUI view's tree over inside the process at all.
    static let isHandedOver: Bool = !Shown(Button("press") {}, height: 60).elements().isEmpty

    private static func listening<T>(_ body: () -> T) -> T {
        let set = NSSelectorFromString("accessibilitySetValue:forAttribute:")
        let application = NSApplication.shared
        guard application.responds(to: set) else { return body() }
        let attribute = "AXEnhancedUserInterface" as NSString
        application.perform(set, with: true as NSNumber, with: attribute)
        defer { application.perform(set, with: false as NSNumber, with: attribute) }
        return body()
    }

    private static func ask(_ object: NSObject, _ key: String) -> Any? {
        object.responds(to: NSSelectorFromString(key)) ? object.value(forKey: key) : nil
    }

    private static func walk(_ element: Any, depth: Int) -> [Element] {
        guard depth < 40, let object = element as? NSObject else { return [] }
        let children = (ask(object, "accessibilityChildren") as? [Any]) ?? []
        let this = Element(
            role: (ask(object, "accessibilityRole") as? String) ?? "",
            label: (ask(object, "accessibilityLabel") as? String) ?? "",
            value: ask(object, "accessibilityValue").map { "\($0)" } ?? "",
            isEnabled: (ask(object, "isAccessibilityEnabled") as? Bool) ?? false,
            object: object)
        return [this] + children.flatMap { walk($0, depth: depth + 1) }
    }
}

@Suite(
    "The settings window, as a screen reader is told it",
    .enabled("this system hands a view's tree over inside the process") {
        await SettingsTree.isHandedOver
    })
@MainActor
struct SettingsTreeTests {
    private typealias Note = SettingsNotes.Note

    private let defaults: UserDefaults
    private let settings: AppSettings
    private let status: DictationStatus
    private let notes = SettingsNotes()

    init() {
        let name = "dev.sayingtype.tests.\(UUID().uuidString)"
        defaults = UserDefaults(suiteName: name)!
        defaults.removePersistentDomain(forName: name)
        settings = AppSettings(
            defaults: defaults, models: [AppSettings.Model(name: "first", title: "First")],
            defaultModel: "first")
        status = DictationStatus()
        status.state = .ready
    }

    private func window(
        devices: [InputDevice] = [], accessibility: PermissionState = .granted
    ) -> SettingsTree.Shown {
        SettingsTree.Shown(
            SettingsView(
                settings: settings, status: status, notes: notes, devices: devices,
                systemInput: nil, microphone: .granted, accessibility: accessibility,
                isLive: false))
    }

    @Test("every explanation has a mark that is a button, named for its setting and closed")
    func marks() throws {
        let window = window()
        // 輸入完成時顯示提示 has words only while it is off, and it is on.
        for note in Note.allCases where note != .results {
            let marks = window.buttons(note.markLabel)
            #expect(marks.count == 1, "\(note)")
            #expect(marks.first?.isEnabled == true, "\(note)")
            #expect(marks.first?.value == SettingsNotes.markValue(open: false), "\(note)")
        }
        #expect(window.buttons(Note.results.markLabel).isEmpty)
        settings.showsResults = false
        #expect(window.buttons(Note.results.markLabel).count == 1)

        // No explanation is in view, and none of them was opened by being looked for.
        #expect(window.place(ofText: SettingsView.limitNote) == nil)
        #expect(window.place(ofText: SettingsView.microphoneNote) == nil)
        #expect(notes.open.isEmpty)
    }

    @Test("pressing a mark opens the explanation under its own row, and again closes it")
    func pressing() throws {
        let window = window()
        let words = SettingsView.fullStopNote(ends: true, mode: .correct)
        #expect(window.place(ofText: words) == nil)

        let mark = try #require(window.buttons(Note.fullStop.markLabel).first)
        #expect(mark.press())
        #expect(notes.open == [.fullStop])
        #expect(
            window.buttons(Note.fullStop.markLabel).first?.value
                == SettingsNotes.markValue(open: true))

        // After its own switch, and before the next setting.
        let all = window.elements()
        let own = try #require(
            all.firstIndex { $0.role == "AXCheckBox" && $0.label == Note.fullStop.title })
        let next = try #require(
            all.firstIndex { $0.role == "AXStaticText" && $0.value == Note.digits.title })
        let place = try #require(window.place(ofText: words))
        #expect(own < place && place < next)

        // What it says follows the switch while it is open.
        settings.endsWithFullStop = false
        #expect(window.place(ofText: words) == nil)
        #expect(
            window.place(ofText: SettingsView.fullStopNote(ends: false, mode: .correct)) != nil)
        settings.endsWithFullStop = true

        let again = try #require(window.buttons(Note.fullStop.markLabel).first)
        #expect(again.press())
        #expect(notes.open.isEmpty)
        #expect(window.place(ofText: words) == nil)
        #expect(
            window.buttons(Note.fullStop.markLabel).first?.value
                == SettingsNotes.markValue(open: false))
    }

    @Test("the full stop switch is named the positive way and shows what is saved, turned round")
    func fullStopSwitch() throws {
        let window = window()
        let first = try #require(window.switches("句尾加句號").first)
        #expect(first.value == "1")
        #expect(first.isEnabled)
        #expect(window.elements().allSatisfy { !$0.label.contains("不加句號") })
        #expect(window.elements().allSatisfy { !$0.value.contains("不加句號") })

        settings.dropsFinalFullStop = true
        #expect(window.switches("句尾加句號").first?.value == "0")
        settings.dropsFinalFullStop = false
        #expect(window.switches("句尾加句號").first?.value == "1")
    }

    @Test("in Raw the three rule switches are greyed out, and their marks still open")
    func raw() throws {
        settings.mode = .raw
        let window = window()
        for note in [Note.hesitation, .fullStop, .digits] {
            let control = try #require(window.switches(note.title).first, "\(note)")
            #expect(!control.isEnabled, "\(note)")
            let mark = try #require(window.buttons(note.markLabel).first, "\(note)")
            #expect(mark.isEnabled, "\(note)")
            #expect(mark.press(), "\(note)")
            #expect(notes.isOpen(note), "\(note)")
        }
        // All three say the same thing there, so it is in view three times.
        let words = SettingsView.fullStopNote(ends: true, mode: .raw)
        #expect(
            window.elements().filter { $0.role == "AXStaticText" && $0.value == words }.count
                == 3)
    }

    @Test("a warning is in view with every explanation closed")
    func warnings() throws {
        let headphones = InputDevice(
            deviceID: 2, uid: "headphones", name: "Headphones", transport: .bluetooth)
        settings.chooseMicrophone(
            InputDevice(deviceID: 1, uid: "display", name: "Display Microphone", transport: .usb))
        status.isWaitingForHoldPermission = true
        // The preview switched on with a model too slow for it: on, and doing nothing.
        settings.showsLivePreview = true
        status.canPreview = false
        let window = window(devices: [headphones], accessibility: .denied)
        #expect(notes.open.isEmpty)
        let said = window.elements().filter { $0.role == "AXStaticText" }.map(\.value)
        #expect(said.contains { $0.contains("要有輔助使用權限才偵測得到") })
        #expect(said.contains { $0.contains("選的麥克風沒有連接") })
        #expect(said.contains { $0.contains("目前的模型不夠快") })
        // And the explanation of the same row is still closed, with its mark there.
        #expect(!said.contains(SettingsView.microphoneNote))
        #expect(window.buttons(Note.microphone.markLabel).count == 1)
        // The preview has nothing to explain while it is on, so no mark: the warning is
        // not something a mark opens.
        #expect(window.buttons(Note.preview.markLabel).isEmpty)

        // With a model that can, or with the switch off, there is no such warning.
        status.canPreview = true
        #expect(!window.elements().contains { $0.value.contains("目前的模型不夠快") })
        status.canPreview = false
        settings.showsLivePreview = false
        #expect(!window.elements().contains { $0.value.contains("目前的模型不夠快") })
        #expect(window.buttons(Note.preview.markLabel).count == 1)
    }
}
