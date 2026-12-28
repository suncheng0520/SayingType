import Foundation

/// What the app says of a trip: one line on its screen while the trip's recording is
/// in front, and what 測試資訊 keeps of the last one.
///
/// **None of it can say which app**: a `Trip` holds no name, and these are made from a
/// `Trip` and nothing else. What 測試資訊 shows is what will tell, from a photograph
/// of the phone's screen, which step a release of iOS stopped.
public enum TripWords {

    /// While the app is on its way back.
    public static let returning = "正在回到原本的 app…"
    /// When it is not going back by itself. Swiping right along the bottom edge is the
    /// system's own way to the app before this one.
    public static let stay = "從螢幕底部往右滑，回到原本的 app"
    /// The one button on the trip's screen. Small, and not the way to finish: the
    /// recording ends and its sentence stays in the app, as when the keyboard cancels.
    public static let cancel = "取消"

    /// The line under the clock on the trip's screen.
    public static func line(for trip: Trip) -> String {
        trip.isUnderWay ? returning : stay
    }

    // MARK: - For 測試資訊

    /// What became of the return.
    public static func outcome(of trip: Trip) -> String {
        switch trip.outcome {
        case nil: "還在進行"
        case .wentBack(let way): "自己回去了（\(name(way))）"
        case .leftByHand: "還沒要求，人先離開了"
        case .ended: "錄音先結束了"
        case .stayed(let why): "沒有回去：\(reason(why, in: trip))"
        }
    }

    /// Which ways were asked, in order.
    public static func tried(in trip: Trip) -> String {
        trip.tried.isEmpty ? "沒有試" : trip.tried.map(name).joined(separator: "、")
    }

    /// Whether the app to go back to was known, and never which.
    public static func host(in trip: Trip) -> String {
        let said = trip.host == nil ? "鍵盤沒給號碼" : "鍵盤有給號碼"
        guard trip.couldLearnHost else { return "不知道，讀不到系統的紀錄；\(said)" }
        switch trip.hostVerdict {
        case .believed: return "知道；\(said)"
        case .nobody: return "不知道，系統沒有說；\(said)"
        case .unpaired: return "不知道，號碼少一邊；\(said)"
        case .another: return "不知道，號碼對不上；\(said)"
        }
    }

    /// Whether the window went up.
    public static func window(in trip: Trip) -> String {
        if trip.windowUpAfter != nil { return "有" }
        return trip.windowAskedAfter == nil ? "沒有，沒有要求" : "沒有，要求了沒上來"
    }

    /// How long after the press the app was in front and began, in milliseconds.
    public static func began(of trip: Trip) -> String {
        trip.pressedAgo.map { String(Int(($0 * 1000).rounded())) } ?? "—"
    }

    /// When each thing happened, in milliseconds after the trip began.
    public static func times(of trip: Trip) -> String {
        let all: [(String, TimeInterval?)] = [
            ("聽", trip.listeningAfter), ("窗", trip.windowUpAfter),
            ("知", trip.hostKnownAfter), ("問", trip.askedBackAfter),
            ("離", trip.leftAfter), ("接", trip.takenAfter),
        ]
        return all.map { name, after in
            "\(name) \(after.map { String(Int(($0 * 1000).rounded())) } ?? "—")"
        }.joined(separator: "　")
    }

    private static func name(_ way: Trip.Way) -> String {
        switch way {
        case .identifier: "識別碼"
        case .address: "網址"
        }
    }

    private static func reason(_ why: Trip.Why, in trip: Trip) -> String {
        switch why {
        case .hostUnknown: "不知道是哪個 app"
        case .noWindow: "小視窗沒有上來"
        case .noWay: "沒有可以用的方法"
        case .notObeyed: "要求了沒有動"
        case .microphoneSlow: "麥克風太慢"
        case .covered: "畫面被系統蓋住"
        }
    }
}
