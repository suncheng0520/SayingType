import Foundation
import SayingTypePlatform

/// What starts and ends a dictation.
package enum Trigger: Hashable, Sendable {
    /// Hold right Command for half a second, speak, let go.
    case holdRightCommand
    /// A key with modifiers: press to start, press again to stop.
    case chord(PushToTalkHotkey.Shortcut)

    /// The triggers offered, the default first.
    @MainActor package static let offered: [(trigger: Trigger, title: String)] =
        [(.holdRightCommand, "按住\(ModifierHoldMonitor.keyTitle) 說話，放開結束")]
        + PushToTalkHotkey.Shortcut.offered.map {
            (.chord($0.shortcut), "\($0.title)・按一下開始，再按一下結束")
        }

    /// Holding right Command unless a chord was chosen since that trigger existed. A chord
    /// stored by an earlier build was only ever the fallback to a default that has since
    /// changed, so it does not count as a choice.
    package static func stored(in defaults: UserDefaults) -> Trigger {
        guard defaults.string(forKey: "trigger.kind") == "chord",
            defaults.object(forKey: "shortcut.keyCode") != nil
        else { return .holdRightCommand }
        return .chord(
            PushToTalkHotkey.Shortcut(
                keyCode: UInt32(defaults.integer(forKey: "shortcut.keyCode")),
                modifiers: UInt32(defaults.integer(forKey: "shortcut.modifiers"))
            ))
    }

    package func store(in defaults: UserDefaults) {
        switch self {
        case .holdRightCommand:
            defaults.set("hold.rightCommand", forKey: "trigger.kind")
        case .chord(let shortcut):
            defaults.set("chord", forKey: "trigger.kind")
            defaults.set(Int(shortcut.keyCode), forKey: "shortcut.keyCode")
            defaults.set(Int(shortcut.modifiers), forKey: "shortcut.modifiers")
        }
    }
}
