import Foundation

/// How long one recording may be, and what is said as its end comes near.
///
/// There has to be an end. A recording started with a press and forgotten has nothing
/// holding it open, and would go on until the memory ran out. But the end used to come at
/// two minutes with nothing said: the key was still down, the person still speaking, and
/// what they said from then on was kept nowhere. So the last seconds are counted down, with
/// a sound, because whoever is dictating looks at the page and not at the indicator, and
/// the end is said when it comes.
package struct RecordingLimit: Equatable, Sendable {

    /// What a person may choose between. Five minutes is the most that has been tried with
    /// every engine; `docs/measurements.md` section 48.
    package static let offered = [2, 3, 4, 5]
    package static let usual = 2

    /// How long before the end it is said to be coming: long enough to finish a sentence.
    package static let notice: TimeInterval = 15

    package let minutes: Int

    package init(minutes: Int) {
        self.minutes = minutes
    }

    package var seconds: TimeInterval { TimeInterval(minutes * 60) }

    /// The whole seconds left, once the end is near enough to say so. Nil until then.
    package func secondsLeft(after elapsed: TimeInterval) -> Int? {
        let left = seconds - elapsed
        guard left <= Self.notice else { return nil }
        return max(0, Int(left.rounded(.up)))
    }

    /// The line of status while listening, or nil to leave it as it was.
    ///
    /// How long it has been is said only once the key has been let go of. While it is held
    /// the hand already knows. How long is left is said either way.
    ///
    /// - Parameters:
    ///   - isLatched: whether the recording goes on without the key.
    ///   - ending: how to finish while it is held, such as "放開右 ⌘ 結束".
    package func status(after elapsed: TimeInterval, isLatched: Bool, ending: String) -> String? {
        let ending = isLatched ? "再按一次結束" : ending
        if let left = secondsLeft(after: elapsed) { return "還剩 \(left) 秒・\(ending)" }
        guard isLatched else { return nil }
        return "\(Self.clock(elapsed))・\(ending)・Esc 取消"
    }

    /// The line of status of a recording begun with the mouse, which says how to end it
    /// with a symbol and not in words: how long it has gone, or near the end how long is
    /// left.
    package func brief(after elapsed: TimeInterval) -> String {
        if let left = secondsLeft(after: elapsed) { return "還剩 \(left) 秒" }
        return Self.clock(elapsed)
    }

    /// Minutes and seconds, as 1:05.
    private static func clock(_ elapsed: TimeInterval) -> String {
        let gone = max(0, Int(elapsed))
        return "\(gone / 60):\(String(format: "%02d", gone % 60))"
    }

    /// Said while what was recorded up to the limit is being recognised.
    package var working: String { "已到 \(minutes) 分鐘上限，辨識中…" }

    /// Said once it has been typed.
    var reached: String { "已到 \(minutes) 分鐘上限，之後說的沒有錄到。" }
}
