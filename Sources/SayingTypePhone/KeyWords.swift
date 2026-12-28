import Foundation

/// What the keyboard says under its round button, and what a screen reader calls the
/// button.
///
/// **Short, at the user's word**: long text on a screen annoys them (2026-12-27). There
/// is room for two lines under a button 112 points across, so each of these says what a
/// person has to do, or where the sentence is, and nothing else. The lines are broken
/// here and not by the screen, so that a break never falls inside a name, and
/// `KeyWordsTests` holds every one of them to two lines of a width that fits the
/// narrowest phone.
///
/// Why a press came to nothing is in the keyboard's log, as a code.
public enum KeyWords {

    /// The line for a remark.
    ///
    /// - Parameter canReadApp: whether the keyboard can read what the app says of itself
    ///   at all. Without Full Access it cannot, and "not standing by" would be the wrong
    ///   thing to send a person to mend.
    public static func line(for remark: KeyDictation.Remark, canReadApp: Bool) -> String {
        switch remark {
        // With Full Access this is said in a field of SayingType's own and nowhere
        // else, since anywhere else the press is a trip. So it does not send a person
        // to the app they are in.
        case .notStandingBy:
            canReadApp ? "要先打開\n「鍵盤待命」" : "要先打開\n「允許完整取用」"
        // Not "press again": an app that is keeping a sentence until it is opened refuses
        // every press, and opening it is what mends that and the other causes too.
        case .noAnswer: "沒有回應\n到 SayingType 看看"
        case .refused: "麥克風打不開\n沒有錄到"
        case .appWentQuiet: "SayingType 沒有回應\n沒有打進去"
        case .noSentence: "沒有聽到內容"
        case .notInTime: "沒有等到句子\n到 SayingType 看看"
        case .cameTooLate: "來不及打進去\n句子在 SayingType 裡"
        case .couldNotType: "沒有打進去\n句子在 SayingType 裡"
        case .appDidNotOpen: "SayingType 沒有打開\n再按一次"
        case .appIsBusy: "SayingType 正在忙\n等一下再按"
        }
    }

    /// The request to begin could not be left for the app.
    public static let didNotBegin = "沒有開始\n再按一次"

    /// What a screen reader calls the round button: what a press does, or what is under
    /// way while a press does nothing new.
    public static func button(_ key: KeyDictation) -> String {
        switch key.phase {
        case .idle, .gaveUp:
            if key.appStandsBy {
                "開始說話"
            } else if key.wouldTrip {
                // Said, because the screen is about to change under whoever cannot see it.
                "開始說話，會先打開 SayingType 再回來"
            } else {
                "開始說話，現在不能用"
            }
        case .opening: "正在打開 SayingType"
        case .asking: "麥克風啟動中"
        case .listening: "結束說話"
        case .awaiting: "辨識中"
        }
    }
}
