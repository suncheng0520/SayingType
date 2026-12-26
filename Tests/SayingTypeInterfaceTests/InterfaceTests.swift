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

    /// Found in a photograph of the real panel: it was sized for no words, which took
    /// less room than one word, and it is not sized again as words arrive.
    @Test("the panel is the same size with no words, one line of them, or two")
    func roomForWordsIsFixed() {
        let panel = FloatingPanel<IndicatorView>(takesClicks: false)
        let twoLines =
            "我昨天讀《奧德賽》和《鼠疫》，我覺得卡繆對「荒謬」的處理跟《異鄉人》有點不同。"
            + "我在用 Ollama 跑本地模型，也試過 WhisperKit"
        let sizes = ["", "卡繆", "WhisperKit", twoLines].map { words in
            panel.size(
                of: IndicatorView(
                    content: IndicatorContent(
                        glyph: .level(IndicatorContent.stillBars),
                        status: "放開右 ⌘ 結束・Esc 取消", words: words)))
        }
        #expect(Set(sizes.map(\.height)).count == 1)
        #expect(Set(sizes.map(\.width)) == [IndicatorContent.wide])
        // The status line, the gap, two lines and the padding above and below.
        #expect(sizes[0].height == 12 + 20 + 9 + IndicatorContent.wordsHeight + 12)
    }

    /// The panel is on screen before the microphone has opened, and it must not jump when
    /// the microphone answers: only the bars and the line of status change.
    @Test("the panel is the same size while the microphone opens as when it listens")
    func openingIsTheSizeOfListening() {
        let panel = FloatingPanel<IndicatorView>(takesClicks: false)
        for words: String? in [nil, ""] {
            let opening = IndicatorContent(glyph: .opening, status: "麥克風啟動中…", words: words)
            let listening = IndicatorContent(
                glyph: .level(IndicatorContent.stillBars), status: "放開右 ⌘ 結束・Esc 取消",
                words: words)
            #expect(opening.cornerRadius == listening.cornerRadius)
            #expect(
                panel.size(of: IndicatorView(content: opening))
                    == panel.size(of: IndicatorView(content: listening)))
        }
    }

    /// The shape handed to the window: what is clear here is outside the panel, shadow
    /// and all. See `FloatingPanel` for the white corners this replaced.
    @Test("the panel's shape is clear outside its corners and solid within")
    func maskShape() throws {
        let radius: CGFloat = 16
        let mask = FloatingPanel<IndicatorView>.mask(cornerRadius: radius)
        // The corners are kept as drawn and only the middle is stretched.
        #expect(mask.capInsets.left >= radius && mask.capInsets.top >= radius)
        #expect(mask.size.width > mask.capInsets.left + mask.capInsets.right)
        #expect(mask.size.height > mask.capInsets.top + mask.capInsets.bottom)

        let side = Int(mask.size.width)
        let bitmap = try #require(
            NSBitmapImageRep(
                bitmapDataPlanes: nil, pixelsWide: side, pixelsHigh: side, bitsPerSample: 8,
                samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0))
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: bitmap)
        mask.draw(in: NSRect(x: 0, y: 0, width: side, height: side))
        NSGraphicsContext.restoreGraphicsState()

        func alpha(_ x: Int, _ y: Int) -> CGFloat {
            bitmap.colorAt(x: x, y: y)?.alphaComponent ?? -1
        }
        for (x, y) in [(0, 0), (side - 1, 0), (0, side - 1), (side - 1, side - 1)] {
            #expect(alpha(x, y) < 0.05)
        }
        #expect(alpha(side / 2, side / 2) > 0.95)
        #expect(alpha(side / 2, 0) > 0.95)
        #expect(alpha(0, side / 2) > 0.95)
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

@Suite("The limit on one recording")
struct RecordingLimitTests {

    private let held = "放開右 ⌘ 結束"

    @Test("five minutes is the most, and the usual limit is one that is offered")
    func offered() {
        #expect(RecordingLimit.offered.max() == 5)
        #expect(RecordingLimit.offered.contains(RecordingLimit.usual))
        #expect(RecordingLimit(minutes: 5).seconds == 300)
    }

    @Test("the last seconds are counted down, and nothing is said of them before")
    func countsDown() {
        for minutes in RecordingLimit.offered {
            let limit = RecordingLimit(minutes: minutes)
            #expect(limit.secondsLeft(after: 0) == nil)
            #expect(limit.secondsLeft(after: limit.seconds - 15.01) == nil)
            #expect(limit.secondsLeft(after: limit.seconds - 15) == 15)
            #expect(limit.secondsLeft(after: limit.seconds - 14.2) == 15)
            #expect(limit.secondsLeft(after: limit.seconds - 0.5) == 1)
            // The timer that ends it may be a moment late.
            #expect(limit.secondsLeft(after: limit.seconds + 0.3) == 0)
        }
    }

    @Test("a held recording says how long is left, and a latched one how long it has been too")
    func statusLine() {
        let limit = RecordingLimit(minutes: 2)
        #expect(limit.status(after: 12, isLatched: false, ending: held) == nil)
        #expect(
            limit.status(after: 72.9, isLatched: true, ending: held) == "1:12・再按一次結束・Esc 取消")
        #expect(limit.status(after: 110, isLatched: false, ending: held) == "還剩 10 秒・放開右 ⌘ 結束")
        #expect(limit.status(after: 110, isLatched: true, ending: held) == "還剩 10 秒・再按一次結束")
    }

    @Test("a recording begun with the mouse says only how long, beside a symbol that stops it")
    func handsFreeLines() {
        let limit = RecordingLimit(minutes: 2)
        #expect(limit.brief(after: 0) == "0:00")
        #expect(limit.brief(after: 72.9) == "1:12")
        #expect(limit.brief(after: 104.9) == "1:44")
        #expect(limit.brief(after: 110) == "還剩 10 秒")
        #expect(limit.brief(after: 120.3) == "還剩 0 秒")
        // The key's lines are as they were.
        #expect(
            limit.status(after: 72.9, isLatched: true, ending: held) == "1:12・再按一次結束・Esc 取消")
    }

    @Test("its panel is a third as wide, and one width from the first second to the last")
    @MainActor
    func handsFreeWidth() {
        #expect(IndicatorContent.compact <= IndicatorContent.wide * 0.4)
        let level: IndicatorContent.Glyph = .level(IndicatorContent.stillBars)
        var lines = ["啟動中…"]
        for minutes in RecordingLimit.offered {
            let limit = RecordingLimit(minutes: minutes)
            lines += stride(from: 0, through: limit.seconds + 1, by: 1).map {
                limit.brief(after: $0)
            }
        }
        for line in Set(lines) {
            // Each fits on its one line, without leaning on the panel's refusal to narrow.
            let content = IndicatorContent(glyph: level, status: line, stops: true)
            #expect(content.width == IndicatorContent.compact, "\(line)")
        }
        // With words to show it is as wide as any recording that shows them.
        #expect(
            IndicatorContent(glyph: level, status: "0:12", words: "", stops: true).width
                == IndicatorContent.wide)
        // And a line that changes in place keeps the symbol.
        let content = IndicatorContent(glyph: level, status: "0:12", stops: true)
        #expect(content.replacingStatus(with: "還剩 15 秒").stops)
    }

    @Test("the countdown fits the narrow panel, so nothing jumps when it begins")
    @MainActor
    func countdownFits() throws {
        let limit = RecordingLimit(minutes: 5)
        for latched in [true, false] {
            let line = try #require(limit.status(after: 285, isLatched: latched, ending: held))
            #expect(
                IndicatorContent(glyph: .working, status: line).width == IndicatorContent.narrow)
        }
    }

    @Test("a sentence ended by the limit is said to be, whatever the setting and before a file")
    func saidAtTheEnd() {
        let limit = RecordingLimit(minutes: 5)
        for notices in [true, false] {
            for outcome in [ResultPanel.Outcome.inserted, .pasted] {
                guard
                    case .warning(let words) = outcome.ending(
                        showingNotices: notices, filesLeftOut: true, limit: limit)
                else {
                    Issue.record("the limit was not said")
                    continue
                }
                #expect(words.contains("5 分鐘上限"))
                #expect(words.contains("沒有錄到"))
                #expect(!words.contains("字典"))
            }
        }
        // What went wrong has its own reason to give.
        #expect(
            ResultPanel.Outcome.copiedBecauseInsertionFailed(reason: "", needsPermission: false)
                .ending(showingNotices: true, limit: limit) == .panel)
    }

    @Test("the settings say that what comes after the limit is lost")
    @MainActor
    func settingsLine() {
        #expect(SettingsView.limitNote.contains("不會錄到"))
        #expect(SettingsView.limitNote.contains("再按一次"))
    }
}

@Suite("The ring by the pointer")
@MainActor
struct PointerRingTests {

    private let screen = NSRect(x: 0, y: 0, width: 1440, height: 900)

    @Test("it stands up and to the right of the pointer, clear of it")
    func beside() {
        let pointer = NSPoint(x: 700, y: 400)
        let frame = PointerRing.frame(beside: pointer, within: screen)
        #expect(frame.midX == pointer.x + PointerRing.offset)
        #expect(frame.midY == pointer.y + PointerRing.offset)
        #expect(!frame.insetBy(dx: PointerRing.margin, dy: PointerRing.margin).contains(pointer))
    }

    @Test("by an edge it goes to the other side, and never off the screen")
    func edges() {
        let right = PointerRing.frame(beside: NSPoint(x: 1430, y: 400), within: screen)
        #expect(right.midX == 1430 - PointerRing.offset)
        let top = PointerRing.frame(beside: NSPoint(x: 700, y: 895), within: screen)
        #expect(top.midY == 895 - PointerRing.offset)
        let corners = [
            NSPoint(x: 0, y: 0), NSPoint(x: 1440, y: 900), NSPoint(x: 0, y: 900),
            NSPoint(x: 1440, y: 0),
        ]
        for corner in corners {
            let frame = PointerRing.frame(beside: corner, within: screen)
            #expect(screen.contains(frame), "\(corner)")
        }
        // On a second screen, to the left of the first.
        let other = NSRect(x: -1920, y: 0, width: 1920, height: 1080)
        #expect(other.contains(PointerRing.frame(beside: NSPoint(x: -5, y: 500), within: other)))
    }
}

@Suite("Where the indicator was put")
struct PanelPlaceTests {

    /// A screen to the left of the first one, with a menu bar and a Dock taken off, so
    /// that nothing here passes only because a screen begins at zero.
    private let visible = NSRect(x: -1600, y: 80, width: 1600, height: 900)
    private let narrow = NSSize(width: 280, height: 44)
    private let wide = NSSize(width: 440, height: 93)

    @Test("a panel comes back to where it was seen")
    func comesBack() {
        let seen = NSRect(origin: NSPoint(x: -1203, y: 517), size: narrow)
        let place = PanelPlace(of: seen, in: visible)
        #expect(place.frame(of: narrow, in: visible) == seen)
        #expect(PanelPlace(stored: place.stored) == place)
    }

    @Test("a wide panel stands on the same point as a narrow one")
    func sizes() {
        let place = PanelPlace(x: 0.5, y: 0.5)
        let small = place.frame(of: narrow, in: visible)
        let large = place.frame(of: wide, in: visible)
        #expect(small.midX == large.midX)
        #expect(small.minY == large.minY)
    }

    @Test("the whole of it is on the screen, wherever it was put and however large it is")
    func staysOnScreen() {
        for x in [0, 0.02, 0.5, 0.98, 1] {
            for y in [0, 0.5, 0.97, 1] {
                for size in [narrow, wide] {
                    let frame = PanelPlace(x: x, y: y).frame(of: size, in: visible)
                    #expect(visible.contains(frame), "\(x), \(y), \(size)")
                    #expect(frame.size == size)
                }
            }
        }
    }

    @Test("a place near an edge is near the same edge of another screen")
    func anotherScreen() {
        let other = NSRect(x: 0, y: 0, width: 3000, height: 1700)
        let place = PanelPlace(
            of: NSRect(x: visible.maxX - 280, y: visible.maxY - 44, width: 280, height: 44),
            in: visible)
        let frame = place.frame(of: narrow, in: other)
        #expect(other.contains(frame))
        #expect(other.maxX - frame.maxX < 150)
        #expect(other.maxY - frame.maxY < 60)
    }

    @Test("only two numbers are a place")
    func stored() {
        #expect(PanelPlace(stored: nil) == nil)
        #expect(PanelPlace(stored: []) == nil)
        #expect(PanelPlace(stored: [0.5, .nan]) == nil)
        #expect(PanelPlace(stored: [0.5, 0.5, 0.5]) == nil)
        #expect(PanelPlace(stored: [7, -7]) == PanelPlace(x: 1, y: 0))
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
        #expect(ResultPanel.stay(for: .pasted) == 1.5)
        #expect(ResultPanel.stay(for: .nothingHeard(reason: "")) == 4)
    }

    @Test("a sentence that went in gets a word and no panel, and one that did not gets the reason")
    func endings() {
        typealias Outcome = ResultPanel.Outcome
        let failed = Outcome.copiedBecauseInsertionFailed(reason: "", needsPermission: false)
        // A write that was read back is a success. A paste was sent and not seen to
        // arrive, so it is called a paste.
        #expect(Outcome.inserted.ending(showingNotices: true) == .notice("輸入成功"))
        #expect(Outcome.pasted.ending(showingNotices: true) == .notice("已貼上"))
        #expect(failed.ending(showingNotices: true) == .panel)

        // With the notices switched off, the one thing still said is that a sentence did
        // not reach the cursor.
        #expect(Outcome.inserted.ending(showingNotices: false) == .nothing)
        #expect(Outcome.pasted.ending(showingNotices: false) == .nothing)
        #expect(failed.ending(showingNotices: false) == .panel)
    }

    @Test("nothing heard is said in a few words, and explained only when the microphone was dead")
    func nothingHeard() {
        typealias Outcome = ResultPanel.Outcome
        let nobodySpoke = Outcome.nothingHeard(reason: "音量正常，但辨識結果是空的。")
        let deadMicrophone = Outcome.nothingHeard(
            reason: "幾乎沒有聲音訊號。", microphoneSilent: true)
        // Whatever the setting: there is no text, and somebody may be waiting for it.
        for showing in [true, false] {
            // A key held with nothing said is not a failure, and is not called one.
            #expect(nobodySpoke.ending(showingNotices: showing) == .remark("沒有聽到內容"))
            // A microphone that gave nothing has a reason to read and something to do.
            #expect(deadMicrophone.ending(showingNotices: showing) == .panel)
        }
        #expect(nobodySpoke.headline == "沒有聽到內容")
        #expect(deadMicrophone.detail == "幾乎沒有聲音訊號。")
        // It stays longer than good news and is gone well inside what a fault gets.
        #expect(ResultPanel.remarkStay > ResultPanel.noticeStay)
        #expect(ResultPanel.remarkStay < ResultPanel.stay(for: deadMicrophone))
    }

    @Test("how loud a recording was says why nothing was heard in it")
    func silences() {
        typealias Silence = ResultPanel.Silence
        // Two seconds at 16 kHz, with one loud sample: the peak is what is looked at.
        func recording(peak: Float) -> [Float] {
            var samples = [Float](repeating: 0.0001, count: 32_000)
            samples[100] = -peak
            return samples
        }

        let dead = Silence(samples: recording(peak: 0.0002))
        #expect(dead.seconds == 2)
        #expect(dead.peak == 0.0002)
        #expect(dead.isMicrophoneSilent)
        #expect(dead.reason.contains("麥克風權限"))
        #expect(dead.reason.contains("2.0 秒"))
        #expect(dead.outcome == .nothingHeard(reason: dead.reason, microphoneSilent: true))
        #expect(dead.outcome.ending(showingNotices: false) == .panel)

        // A quiet room through a working microphone, at the level one was measured at.
        // The level this used to be judged by, 0.004, was a hair under it.
        let room = Silence(samples: recording(peak: 0.0043))
        #expect(!room.isMicrophoneSilent)
        #expect(room.outcome.ending(showingNotices: true) == .remark("沒有聽到內容"))
        #expect(Silence(samples: recording(peak: Silence.noSignal)).isMicrophoneSilent == false)

        let faint = Silence(samples: recording(peak: 0.01))
        #expect(!faint.isMicrophoneSilent)
        #expect(faint.reason.contains("微弱"))
        #expect(faint.outcome.ending(showingNotices: true) == .remark("沒有聽到內容"))

        // A room with a person in it who said nothing.
        let quietRoom = Silence(samples: recording(peak: 0.2))
        #expect(!quietRoom.isMicrophoneSilent)
        #expect(quietRoom.reason.contains("音量正常"))
        #expect(quietRoom.outcome == .nothingHeard(reason: quietRoom.reason))
        #expect(quietRoom.outcome.ending(showingNotices: true) == .remark("沒有聽到內容"))

        // No recording at all is no signal.
        let none = Silence(samples: [])
        #expect(none.seconds == 0)
        #expect(none.isMicrophoneSilent)
    }

    @Test("a file of one's own that was left out is said with the sentence that went in")
    func aFileLeftOut() {
        typealias Outcome = ResultPanel.Outcome
        // Whatever the setting: it is a problem, and its only other sign is in the menu.
        for showing in [true, false] {
            guard
                case .warning(let written) = Outcome.inserted.ending(
                    showingNotices: showing, filesLeftOut: true),
                case .warning(let pasted) = Outcome.pasted.ending(
                    showingNotices: showing, filesLeftOut: true)
            else {
                Issue.record("a file left out was not said")
                return
            }
            #expect(written.hasPrefix("輸入成功。"))
            #expect(pasted.hasPrefix("已貼上。"))
            #expect(pasted.contains("選單"))
        }
        // Not on top of a failure, which has a reason of its own to give.
        let failed = Outcome.copiedBecauseInsertionFailed(reason: "", needsPermission: false)
        #expect(failed.ending(showingNotices: true, filesLeftOut: true) == .panel)
        // Nor on a sentence that never was: it is still owed to the next one that goes in.
        #expect(
            Outcome.nothingHeard(reason: "").ending(showingNotices: true, filesLeftOut: true)
                == .remark("沒有聽到內容"))
    }

    @Test("the word that a sentence went in is gone within a second and a half")
    func theNoticeIsBrief() {
        let gone = ResultPanel.noticeStay + FloatingPanel<IndicatorView>.leaving
        #expect(gone > 0.6)
        #expect(gone < 1.5)
    }

    @Test("a failure shown unasked says where the sentence is, and is the short form")
    func theShortForm() {
        let outcome = ResultPanel.Outcome.copiedBecauseInsertionFailed(
            reason: "寫不進目前的欄位。", needsPermission: false)
        let unasked = ResultContent(
            id: 1, recognised: "卡謬", result: text("卡繆"), outcome: outcome, brief: true)
        #expect(unasked.isBrief)
        #expect(unasked.headline == "輸入失敗，可到歷史記錄找回")
        #expect(unasked.detail == "寫不進目前的欄位。")
        // Somebody who asks to see the last sentence gets all of it.
        let asked = ResultContent(
            id: 2, recognised: "卡謬", result: text("卡繆"), outcome: outcome)
        #expect(!asked.isBrief)
        #expect(asked.text == "卡繆")
        #expect(asked.heard == "卡謬")
    }

    /// A paste is sent to whatever has the keyboard and is not seen to arrive, so it is
    /// not called more than it is, and it is not called a problem either.
    @Test("a paste says it was pasted, and is not a problem")
    func pasted() {
        let pasted = ResultContent(
            id: 1, recognised: "卡繆", result: text("卡繆"), outcome: .pasted)
        #expect(pasted.headline == "已貼上")
        #expect(!pasted.isProblem)
        #expect(pasted.detail.isEmpty)
        let written = ResultContent(
            id: 2, recognised: "卡繆", result: text("卡繆"), outcome: .inserted)
        #expect(written.headline == "已輸入")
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
            IndicatorContent(glyph: .opening, status: "麥克風啟動中…"), "0-opening")
        try indicator(
            IndicatorContent(glyph: .opening, status: "麥克風啟動中…", words: ""),
            "0-opening-with-room-for-words")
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
        // All that is shown for a sentence that went where it should.
        try indicator(
            IndicatorContent(glyph: .symbol("checkmark.circle.fill", .good), status: "已貼上"),
            "10-went-in-pasted")
        try indicator(
            IndicatorContent(glyph: .symbol("checkmark.circle.fill", .good), status: "輸入成功"),
            "11-went-in-written")
        if case .warning(let words) = ResultPanel.Outcome.pasted.ending(
            showingNotices: true, filesLeftOut: true)
        {
            try indicator(
                IndicatorContent(
                    glyph: .symbol("exclamationmark.triangle.fill", .warning), status: words),
                "12-went-in-file-left-out")
        }
        // The last seconds before the limit, and what is said at it.
        let limit = RecordingLimit(minutes: 5)
        if let line = limit.status(after: 288, isLatched: false, ending: "放開右 ⌘ 結束") {
            try indicator(IndicatorContent(glyph: level, status: line), "14-near-the-limit")
        }
        try indicator(
            IndicatorContent(glyph: .working, status: limit.working), "15-at-the-limit")
        if case .warning(let words) = ResultPanel.Outcome.inserted.ending(
            showingNotices: true, limit: limit)
        {
            try indicator(
                IndicatorContent(
                    glyph: .symbol("exclamationmark.triangle.fill", .warning), status: words),
                "16-ended-by-the-limit")
        }
        // A recording begun with the mouse: how long, and a symbol to stop it.
        try indicator(
            IndicatorContent(glyph: level, status: limit.brief(after: 72), stops: true),
            "17-hands-free")
        try indicator(
            IndicatorContent(glyph: level, status: limit.brief(after: 288), stops: true),
            "18-hands-free-near-the-limit")
        try indicator(
            IndicatorContent(glyph: .opening, status: "啟動中…", stops: true),
            "19-hands-free-opening")
        // A key held with nothing said.
        if case .remark(let words) = ResultPanel.Outcome.nothingHeard(reason: "").ending(
            showingNotices: true)
        {
            try indicator(
                IndicatorContent(glyph: .symbol("info.circle.fill", .plain), status: words),
                "13-nothing-heard")
        }
    }

    @Test("the ring by the pointer", .enabled(if: SnapshotTests.folder != nil))
    func ring() throws {
        for dark in [true, false] {
            // Over a page and over a dark picture, which is what it stands over.
            for (progress, name) in [
                (0.27, "ring-1-appears"), (0.7, "ring-2-filling"), (1.0, "ring-3-full"),
            ] {
                _ = try draw(
                    HStack(spacing: 0) {
                        RingView(progress: progress).background(Color.white)
                        RingView(progress: progress).background(Color(white: 0.15))
                    },
                    named: name, dark: dark)
            }
        }
    }

    @Test("the result", .enabled(if: SnapshotTests.folder != nil))
    func results() throws {
        let cases: [(String, String, String, ResultPanel.Outcome)] = [
            ("1-inserted", "我昨天讀《奧德賽》和《鼠疫》", "我昨天讀奧德賽跟鼠疫", .inserted),
            ("2-inserted-same", "今天天氣很好。", "今天天氣很好。", .inserted),
            ("2-pasted", "今天天氣很好。", "今天天氣很好。", .pasted),
            (
                "3-not-inserted", "我昨天讀《奧德賽》和《鼠疫》", "我昨天讀奧德賽跟鼠疫",
                .copiedBecauseInsertionFailed(
                    reason: "沒有輔助使用權限。重新建置過的 app 在 macOS 眼中是新的程式，之前授權過的不算。",
                    needsPermission: true)
            ),
            (
                "4-nothing-heard", "", "",
                .nothingHeard(
                    reason: "錄到 2.1 秒，但幾乎沒有聲音訊號（峰值 0.0002）。可能是沒有麥克風權限、輸入裝置選錯，或該裝置靜音。",
                    microphoneSilent: true)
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

        // What is shown unasked when a sentence did not reach the cursor: the short form.
        let reasons: [(String, String, Bool)] = [
            (
                "5-failed-no-permission",
                "沒有輔助使用權限。重新建置過的 app 在 macOS 眼中是新的程式，之前授權過的不算，"
                    + "要到「系統設定 → 隱私權與安全性 → 輔助使用」重新勾選。文字已複製到剪貼簿。",
                true
            ),
            ("6-failed-no-field", "寫不進目前的欄位，也送不出貼上。文字在剪貼簿裡，手動貼上即可。", false),
        ]
        for (name, reason, needsPermission) in reasons {
            let content = ResultContent(
                id: 1, recognised: "我昨天讀奧德賽跟鼠疫",
                result: AnnotatedText(raw: "我昨天讀《奧德賽》和《鼠疫》"),
                outcome: .copiedBecauseInsertionFailed(
                    reason: reason, needsPermission: needsPermission),
                brief: true)
            for dark in [true, false] {
                _ = try draw(
                    onPanel(
                        ResultView(content: content, actions: ResultActions()), radius: 16,
                        dark: dark),
                    named: "result-\(name)", dark: dark)
            }
        }

        // And when nothing was heard because the microphone gave no signal: the one
        // kind of nothing that gets more than a few words in the indicator.
        let silent = ResultPanel.Silence(samples: [Float](repeating: 0.0002, count: 33_600))
        let content = ResultContent(
            id: 1, recognised: "", result: AnnotatedText(raw: ""), outcome: silent.outcome,
            brief: true)
        for dark in [true, false] {
            _ = try draw(
                onPanel(
                    ResultView(content: content, actions: ResultActions()), radius: 16,
                    dark: dark),
                named: "result-7-microphone-silent", dark: dark)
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
        /// The window with these explanations open, and every other closed as it opens.
        func window(
            open: Set<SettingsNotes.Note> = [], devices: [InputDevice]? = nil,
            accessibility: PermissionState = .granted
        ) -> SettingsView {
            SettingsView(
                settings: settings, status: status, notes: SettingsNotes(open: open),
                devices: devices ?? [display, headphones], systemInput: headphones,
                microphone: .granted, accessibility: accessibility, isLive: false)
        }

        // As it opens: every explanation closed, a mark on each row that has one.
        for dark in [true, false] {
            _ = try draw(window(), named: "settings-1-ready", dark: dark, height: 1240)
        }

        // The mouse switched on, which shows how long to hold; how to end is in its
        // explanation, open here.
        settings.startsByMouse = true
        _ = try draw(
            window(open: [.mouse]), named: "settings-3-mouse", dark: false, height: 1360)
        settings.startsByMouse = false

        // Keeping on, with what is kept and the button to delete it.
        settings.keepsHistory = true
        status.keptHistory = HistoryStore.Summary(sentences: 1_284, bytes: 3_412_000)
        _ = try draw(
            window(open: [.keeping]), named: "settings-4-history", dark: false, height: 1340)
        settings.keepsHistory = false
        status.keptHistory = .none

        // The digits switch on, and what it writes and leaves alone, opened.
        settings.writesDigitsAsFigures = true
        _ = try draw(
            window(open: [.digits]), named: "settings-5-digits", dark: false, height: 1300)
        settings.writesDigitsAsFigures = false

        // The full stop switch both ways, with its explanation open: on, as it is until
        // changed, and off.
        _ = try draw(
            window(open: [.fullStop]), named: "settings-6-full-stop-on", dark: false,
            height: 1300)
        settings.endsWithFullStop = false
        _ = try draw(
            window(open: [.fullStop]), named: "settings-6-full-stop-off", dark: false,
            height: 1280)
        settings.endsWithFullStop = true

        // Every explanation open at once, which is the most the window can hold. The two
        // switches that have words only while off are switched off for it.
        settings.showsResults = false
        for dark in [true, false] {
            _ = try draw(
                window(open: Set(SettingsNotes.Note.allCases)), named: "settings-7-all-open",
                dark: dark, height: 1640)
        }
        settings.showsResults = true

        // "Raw" applies no rules: the three switches are greyed out, and their marks are
        // not, because the explanation is what says why.
        settings.mode = .raw
        _ = try draw(
            window(open: [.hesitation]), named: "settings-8-raw", dark: false, height: 1260)
        settings.mode = .correct

        // Everything that can be wrong at once: the chosen microphone unplugged, a
        // permission missing, the model still loading, the key not yet watchable, the
        // preview asked of a model too slow for it, and a file of the person's own rules
        // that could not be read. No explanation is open, and every warning is in view
        // all the same.
        status.state = .loading
        status.modelIsInstalled = false
        status.isWaitingForHoldPermission = true
        status.triggerHint = "按 ⌥Space 開始，再按一次結束"
        // The preview asked for, with a model too slow to give it.
        settings.showsLivePreview = true
        status.canPreview = false
        status.personalFileProblems = [
            "rules/my-rules.yaml: it is not a valid rule file: rule \"personal.see-you\": "
                + "its replacement has \\1; a group is written $1",
            "dictionary/my-terms.yaml: entry 2 under \"machines\" (四號機) has the key "
                + "\"not_preceded_by\", which is not one a dictionary entry has; "
                + "did you mean \"notPrecededBy\"?",
        ]
        _ = try draw(
            window(devices: [headphones], accessibility: .denied),
            named: "settings-2-troubles", dark: false, height: 1480)
    }

    /// Stands in for the window a view is shown in, whose colour it is drawn over.
    private func inWindow<V: View>(_ view: V) -> some View {
        view.background(Color(nsColor: .windowBackgroundColor))
    }

    @Test("the history window", .enabled(if: SnapshotTests.folder != nil))
    func historyWindow() throws {
        let model = HistoryModel()
        for dark in [true, false] {
            _ = try draw(
                inWindow(HistoryView(model: model)), named: "history-1-empty", dark: dark,
                height: 320)
        }

        model.entries = try HistorySamples.history().entries
        let newest = try #require(model.entries.first?.id)
        let guessed = model.entries[1].id
        for dark in [true, false] {
            _ = try draw(
                inWindow(HistoryView(model: model)), named: "history-2-sentences", dark: dark,
                height: 420)
        }

        // A form filled in and found good, and a lesson already kept.
        let lesson = try HistorySamples.lesson("記下來", "寫下來")
        model.tryLesson = { _, _, _ in
            .ready(lesson, sentence: "我讀《奧德賽》和《鼠疫》的時候，用 WhisperKit 寫下來")
        }
        var teaching = HistoryView(model: model)
        teaching.opened = [
            newest: HistoryRow.Opened(heard: "記下來", meant: "寫下來"),
            guessed: HistoryRow.Opened(
                kept: HistoryRow.Kept(
                    lesson: try HistorySamples.lesson("歐迪西", "《奧德賽》"),
                    sentence: "卡繆寫的那本書我在《奧德賽》之後才讀")),
        ]
        for dark in [true, false] {
            _ = try draw(
                inWindow(teaching), named: "history-3-teaching", dark: dark, height: 560)
        }

        // A form whose lesson cannot be taken, in a mode that would not use it anyway.
        model.forgetTrial()
        model.tryLesson = { _, _, _ in .refused(.isATerm("《奧德賽》")) }
        var refused = HistoryView(model: model)
        refused.opened = [newest: HistoryRow.Opened(heard: "《奧德賽》", meant: "奧德賽記")]
        _ = try draw(inWindow(refused), named: "history-4-refused", dark: false, height: 520)

        // What a rule took out, which has nothing to show for itself but the saying so.
        let hesitant = HistoryModel()
        hesitant.entries = Array(try HistorySamples.history().entries.suffix(1))
        for dark in [true, false] {
            _ = try draw(
                inWindow(HistoryView(model: hesitant)), named: "history-5-removed", dark: dark,
                height: 260)
        }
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

    /// A plain white window of this process's own, to stand behind a panel.
    ///
    /// It is what makes a photograph safe to take and possible to judge: everything in
    /// the picture is ours, whatever the person at the machine has open, and what shows
    /// through a panel's corners is a known white.
    ///
    /// - Parameter written: whether it has lines of text on it, for judging how much of a
    ///   page can be read through a panel, and the panel over a page.
    private func page(behind rect: NSRect, written: Bool = false) -> NSWindow {
        let window = NSWindow(
            contentRect: rect, styleMask: [.borderless], backing: .buffered, defer: false)
        window.level = NSWindow.Level(rawValue: NSWindow.Level.floating.rawValue - 1)
        window.backgroundColor = .white
        window.hasShadow = false
        window.ignoresMouseEvents = true
        if written {
            let line = "今天天氣很好，我們去公園走走。The quick brown fox jumps over the lazy dog. "
            let text = NSTextField(
                wrappingLabelWithString: String(repeating: line, count: 12))
            text.font = .systemFont(ofSize: 14)
            text.textColor = .black
            text.frame = NSRect(origin: .zero, size: rect.size)
            window.contentView?.addSubview(text)
        }
        window.orderFrontRegardless()
        return window
    }

    /// Photographs part of the screen, or returns nil where that cannot be done.
    ///
    /// Looked up by name because it is no longer offered to new code: its replacement
    /// wants Screen Recording to be allowed even for a process's own windows, and this
    /// does not. The day it is gone there is no picture, and what needs one says so.
    private func photograph(_ rect: NSRect, as name: String) -> NSBitmapImageRep? {
        typealias Capture = @convention(c) (CGRect, UInt32, UInt32, UInt32) -> Unmanaged<CGImage>?
        guard
            let symbol = dlsym(UnsafeMutableRawPointer(bitPattern: -2), "CGWindowListCreateImage"),
            let first = NSScreen.screens.first
        else { return nil }
        let capture = unsafeBitCast(symbol, to: Capture.self)
        // Quartz counts down from the top of the first screen, AppKit up from its bottom.
        let flipped = CGRect(
            x: rect.minX, y: first.frame.maxY - rect.maxY, width: rect.width, height: rect.height)
        // Windows that are on screen (1), at the screen's own resolution.
        guard let image = capture(flipped, 1, 0, 0)?.takeRetainedValue() else { return nil }
        let picture = NSBitmapImageRep(cgImage: image)
        if let folder = Self.folder, let png = picture.representation(using: .png, properties: [:])
        {
            try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            try? png.write(to: folder.appendingPathComponent("\(name).png"))
        }
        return picture
    }

    /// Photographs a panel over a white page of our own, with some room around it.
    private func photograph<V: View>(
        _ panel: FloatingPanel<V>, as name: String, overWriting: Bool = false
    ) async throws -> (picture: NSBitmapImageRep, margin: CGFloat)? {
        guard let frame = panel.frame else { return nil }
        let margin: CGFloat = 40
        let around = frame.insetBy(dx: -margin, dy: -margin)
        let page = page(behind: around, written: overWriting)
        defer { page.orderOut(nil) }
        try await wait(0.25)
        guard let picture = photograph(around, as: name) else {
            print("no photograph of \(name): this system would not take one")
            return nil
        }
        return (picture, margin)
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
        _ = try await photograph(indicator.panel, as: "onscreen-indicator")

        // The same panel, narrower, for a notice.
        indicator.show(message: "已取消")
        try await wait(0.4)
        try expectAtBottomCentre(indicator.panel)
        #expect(indicator.panel.frame?.width == IndicatorContent.narrow)
        _ = try await photograph(indicator.panel, as: "onscreen-notice")
    }

    /// Reported by the person using it: "all four corners have a white edge". Nothing
    /// drawn off screen showed it, and neither did the panel the first time it appeared.
    /// It came once the panel had changed size, when the system took the window for a
    /// rectangle and left its corners without their shadow.
    ///
    /// The indicator has had no shadow since the same person asked for its dark edge to
    /// go, which was the shadow. What this holds now is the shape: outside the rounded
    /// corners there is the page and nothing else, and inside the edge there is the panel.
    @Test(
        "nothing is drawn outside the rounded corners after the panel has changed size",
        .enabled(if: OnScreenTests.isAsked))
    func corners() async throws {
        _ = NSApplication.shared
        // With nothing showing through, and with as much as the app begins with.
        for (transparency, suffix) in [(0, ""), (AppSettings.usualTransparency, "-transparent")] {
            let indicator = RecordingIndicator()
            defer { indicator.hide() }
            indicator.arrange(transparency: transparency, place: nil)

            // As it goes in the app: a narrow notice, then the wide panel of a sentence.
            indicator.show(message: "已取消")
            try await wait(0.3)
            indicator.hide()
            try await wait(0.2)
            indicator.show(opening: "麥克風啟動中…", previewing: true)
            try await wait(0.3)
            _ = try await photograph(indicator.panel, as: "onscreen-opening\(suffix)")
            indicator.show(ending: "放開右 ⌘ 結束", previewing: true)
            for peak: Float in [0.02, 0.2, 0.08, 0.3, 0.05] { indicator.update(peak: peak) }
            indicator.update(preview: "我昨天讀《奧德賽》和《鼠疫》")
            try await wait(0.4)

            guard
                let (picture, margin) = try await photograph(
                    indicator.panel, as: "onscreen-corners\(suffix)")
            else { return }
            let frame = try #require(indicator.panel.frame)
            let scale = CGFloat(picture.pixelsWide) / (frame.width + 2 * margin)
            func brightness(x: CGFloat, y: CGFloat) throws -> CGFloat {
                let colour = try #require(picture.colorAt(x: Int(x * scale), y: Int(y * scale)))
                return try #require(colour.usingColorSpace(.sRGB)).brightnessComponent
            }
            // A point and a half inside each bottom corner of the window's rectangle,
            // which is outside its rounded shape. With no shadow, the white page is all
            // that may be there: a background that filled the rectangle would show.
            let inside: CGFloat = 1.5
            let bottom = margin + frame.height - inside
            for x in [margin + inside, margin + frame.width - inside] {
                #expect(
                    try brightness(x: x, y: bottom) > 0.99,
                    "something is drawn outside a rounded corner, transparency \(transparency)")
            }
            // And the panel is there: the middle of its bottom edge is not the page.
            #expect(
                try brightness(x: margin + frame.width / 2, y: bottom - 2) < 0.985,
                "the panel's background is not at its bottom edge, transparency \(transparency)")
            // No dark line round it: just outside the middle of the bottom edge is the
            // page too, where a shadow was darkest.
            #expect(
                try brightness(x: margin + frame.width / 2, y: margin + frame.height + 1.5) > 0.99,
                "there is a shadow under the indicator, transparency \(transparency)")
        }
    }

    /// What says a sentence went in: a word in the indicator, which rises as it fades.
    /// Checked on the real screen because nothing drawn off it moves, and because a press
    /// made while the word is on its way out must find the panel whole and in its place.
    @Test(
        "a notice rises and is gone, and comes back whole when it is asked for again",
        .enabled(if: OnScreenTests.isAsked))
    func leaving() async throws {
        _ = NSApplication.shared
        let front = NSWorkspace.shared.frontmostApplication?.processIdentifier
        let indicator = RecordingIndicator()
        defer { indicator.hide() }
        let leaving = FloatingPanel<IndicatorView>.leaving

        indicator.show(message: "已貼上", tone: .good)
        try await wait(0.4)
        let resting = try #require(indicator.panel.frame)
        try expectAtBottomCentre(indicator.panel)
        _ = try await photograph(indicator.panel, as: "onscreen-went-in")

        // Left alone, it goes.
        indicator.leave()
        #expect(indicator.panel.isLeaving)
        try await wait(leaving / 2)
        // Half way it is partly faded and partly risen, which is to say that something
        // is drawing it going: measured at 0.63 and 5 points. Not asked of a machine too
        // busy to have looked in time.
        if indicator.panel.isLeaving {
            let opacity = try #require(indicator.panel.opacity)
            #expect(opacity > 0 && opacity < 1)
            if !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
                let risen = (indicator.panel.frame?.minY ?? 0) - resting.minY
                #expect(risen > 0 && risen < FloatingPanel<IndicatorView>.rise)
            }
        }
        try await wait(leaving / 2 + 0.3)
        #expect(!indicator.panel.isVisible)
        #expect(!indicator.panel.isLeaving)

        // The next thing shown is whole and where it belongs.
        indicator.show(message: "已貼上", tone: .good)
        try await wait(0.3)
        #expect(indicator.panel.frame == resting)
        #expect(indicator.panel.opacity == 1)

        // Asked for again while it is on its way out, as a key pressed straight after a
        // sentence asks: it is not taken away, and it is not left faded or risen.
        indicator.leave()
        try await wait(leaving / 2)
        indicator.show(ending: "放開右 ⌘ 結束")
        try await wait(leaving + 0.4)
        #expect(indicator.panel.isVisible)
        #expect(!indicator.panel.isLeaving)
        #expect(indicator.panel.opacity == 1)
        try expectAtBottomCentre(indicator.panel)
        #expect(indicator.panel.frame?.minY == resting.minY)
        _ = try await photograph(indicator.panel, as: "onscreen-after-leaving")

        #expect(NSApp.keyWindow == nil)
        #expect(NSWorkspace.shared.frontmostApplication?.processIdentifier == front)
    }

    /// Dragged by calling what the mouse would call, with points of our own: nothing here
    /// moves the pointer of the person at the machine.
    @Test(
        "the indicator goes where it is dragged, stays there, and takes no focus",
        .enabled(if: OnScreenTests.isAsked))
    func dragging() async throws {
        _ = NSApplication.shared
        let front = NSWorkspace.shared.frontmostApplication?.processIdentifier
        let indicator = RecordingIndicator()
        let panel = indicator.panel
        defer { indicator.hide() }
        var told: [PanelPlace] = []
        indicator.onMoved = { told.append($0) }
        // A click, which ends a recording begun with the mouse; a drag is not one.
        var clicks = 0
        indicator.onClick = { clicks += 1 }

        indicator.show(ending: "放開右 ⌘ 結束")
        try await wait(0.3)
        let start = try #require(panel.frame)
        let visible = try #require(panel.visibleFrameOfItsScreen)
        let pointer = NSPoint(x: start.midX + 30, y: start.midY)

        // Which presses are on it, for the key that would otherwise take one for a
        // shortcut and throw the sentence away.
        #expect(indicator.takesPress(at: pointer))
        #expect(!indicator.takesPress(at: NSPoint(x: start.minX - 5, y: start.midY)))

        // A click that slips a point is not a drag.
        panel.takeHold(at: pointer)
        #expect(indicator.isHeld)
        panel.move(to: NSPoint(x: pointer.x + 1, y: pointer.y + 1))
        panel.letGo()
        #expect(panel.frame == start)
        #expect(told.isEmpty)
        #expect(clicks == 1)

        // Dragged, with the line of status changing under way, as it does every second
        // of a latched recording: it does not jump back to where the drag began.
        panel.takeHold(at: pointer)
        panel.move(to: NSPoint(x: pointer.x - 200, y: pointer.y + 240))
        let there = start.offsetBy(dx: -200, dy: 240)
        #expect(panel.frame == there)
        indicator.setStatus("0:12・再按一次結束・Esc 取消")
        #expect(panel.frame == there)
        #expect(told.isEmpty)
        panel.letGo()
        #expect(!indicator.isHeld)
        #expect(told.count == 1)
        #expect(clicks == 1)

        // The next one, and a wide one, stand on the same point.
        indicator.hide()
        indicator.show(message: "已取消")
        #expect(panel.frame?.midX == there.midX)
        #expect(panel.frame?.minY == there.minY)
        indicator.show(ending: "放開右 ⌘ 結束", previewing: true)
        #expect(panel.frame?.width == IndicatorContent.wide)
        #expect(panel.frame?.midX == there.midX)
        #expect(panel.frame?.minY == there.minY)

        // Pulled past the corner of the screen, all of it stays on.
        let now = try #require(panel.frame)
        panel.takeHold(at: NSPoint(x: now.midX, y: now.midY))
        panel.move(to: NSPoint(x: visible.minX + 2, y: visible.maxY - 2))
        let cornered = try #require(panel.frame)
        #expect(visible.contains(cornered))
        #expect(cornered.minX == visible.minX && cornered.maxY == visible.maxY)

        // Taken away from under the pointer, it is let go of, and the place is kept. It
        // was not clicked.
        indicator.leave()
        #expect(!indicator.isHeld)
        #expect(told.count == 2)
        #expect(clicks == 1)
        try await wait(FloatingPanel<IndicatorView>.leaving + 0.2)
        #expect(!panel.isVisible)
        #expect(!indicator.takesPress(at: NSPoint(x: cornered.midX, y: cornered.midY)))

        // Put back.
        indicator.arrange(transparency: 0, place: nil)
        indicator.show(message: "已取消")
        try expectAtBottomCentre(panel)

        // What a real press does on its way in: the panel takes it, whatever is drawn
        // under it, and neither it nor this process comes forward for it.
        let window = try #require(panel.windowNumber.flatMap { NSApp.window(withWindowNumber: $0) })
        #expect(!window.ignoresMouseEvents)
        func press(_ type: NSEvent.EventType) throws -> NSEvent {
            try #require(
                NSEvent.mouseEvent(
                    with: type, location: NSPoint(x: 60, y: 20), modifierFlags: [],
                    timestamp: ProcessInfo.processInfo.systemUptime,
                    windowNumber: window.windowNumber, context: nil, eventNumber: 0,
                    clickCount: 1, pressure: 1))
        }
        window.sendEvent(try press(.leftMouseDown))
        #expect(indicator.isHeld)
        window.sendEvent(try press(.leftMouseUp))
        #expect(!indicator.isHeld)
        #expect(clicks == 2)
        try await wait(0.2)
        #expect(NSApp.keyWindow == nil)
        #expect(!NSApp.isActive)
        #expect(NSWorkspace.shared.frontmostApplication?.processIdentifier == front)
    }

    /// The indicator of a recording begun with the mouse: small, the same size all the way,
    /// and a stop symbol that a click ends it with and a drag still only moves.
    @Test(
        "a recording begun with the mouse has a small indicator whose stop symbol is clicked",
        .enabled(if: OnScreenTests.isAsked))
    func handsFree() async throws {
        _ = NSApplication.shared
        let front = NSWorkspace.shared.frontmostApplication?.processIdentifier
        let indicator = RecordingIndicator()
        let panel = indicator.panel
        defer {
            indicator.hide()
            NSApp.appearance = nil
        }
        var clicks = 0
        indicator.onClick = { clicks += 1 }
        let limit = RecordingLimit(minutes: 5)

        for (look, name) in [("dark", NSAppearance.Name.darkAqua), ("light", .aqua)] {
            NSApp.appearance = NSAppearance(named: name)
            indicator.arrange(transparency: AppSettings.usualTransparency, place: nil)
            indicator.show(handsFree: "啟動中…", listening: false)
            try await wait(0.3)
            let opening = try #require(panel.frame)
            #expect(opening.width == IndicatorContent.compact)
            _ = try await photograph(panel, as: "onscreen-hands-free-opening-\(look)")

            indicator.show(handsFree: limit.brief(after: 0), listening: true)
            for (second, peak) in zip([1.0, 2, 3, 72], [Float(0.02), 0.2, 0.08, 0.3]) {
                indicator.update(peak: peak)
                indicator.setStatus(limit.brief(after: second))
            }
            try await wait(0.3)
            #expect(panel.frame == opening)
            // Where every panel stands until it is moved, small as this one is.
            let screen = try #require(panel.visibleFrameOfItsScreen)
            #expect(abs(opening.midX - screen.midX) <= 1)
            #expect(opening.minY == screen.minY + 120)
            _ = try await photograph(panel, as: "onscreen-hands-free-\(look)")

            indicator.setStatus(limit.brief(after: 288))
            try await wait(0.3)
            #expect(panel.frame == opening)
            _ = try await photograph(panel, as: "onscreen-hands-free-near-the-limit-\(look)")
            #expect(NSApp.keyWindow == nil)
            #expect(!NSApp.isActive)
            #expect(NSWorkspace.shared.frontmostApplication?.processIdentifier == front)
            indicator.hide()
        }

        // The stop symbol, at the end of the line: a click on it is a click, and a drag
        // that begins on it moves the panel and is not one.
        indicator.arrange(transparency: 0, place: nil)
        indicator.show(handsFree: limit.brief(after: 5), listening: true)
        try await wait(0.2)
        let frame = try #require(panel.frame)
        let stop = NSPoint(
            x: frame.maxX - IndicatorContent.padding - IndicatorContent.stopWidth / 2,
            y: frame.midY)
        #expect(indicator.takesPress(at: stop))
        panel.takeHold(at: stop)
        panel.letGo()
        #expect(clicks == 1)
        panel.takeHold(at: stop)
        panel.move(to: NSPoint(x: stop.x - 150, y: stop.y + 90))
        panel.letGo()
        #expect(clicks == 1)
        #expect(panel.frame == frame.offsetBy(dx: -150, dy: 90))
        indicator.arrange(transparency: 0, place: nil)
    }

    /// What shows through is looked for in a photograph, because the numbers were right
    /// for a panel that was not there to be seen. The system fades a panel it takes away,
    /// and went on fading this one after it had been shown again.
    @Test(
        "what is behind the indicator shows through it, and what is written on it stays",
        .enabled(if: OnScreenTests.isAsked))
    func transparency() async throws {
        _ = NSApplication.shared
        let indicator = RecordingIndicator()
        let panel = indicator.panel
        defer {
            indicator.hide()
            NSApp.appearance = nil
        }
        let usual = AppSettings.usualTransparency
        let most = AppSettings.indicatorTransparencies.upperBound

        for (look, name) in [("dark", NSAppearance.Name.darkAqua), ("light", .aqua)] {
            NSApp.appearance = NSAppearance(named: name)
            var solid: CGFloat = 0
            for transparency in [0, usual, most] {
                let called = "onscreen-transparent-\(look)-\(Int((transparency * 100).rounded()))"
                // The time round before ended with the panel hidden a moment ago.
                indicator.arrange(transparency: transparency, place: nil)
                indicator.show(ending: "放開右 ⌘ 結束", previewing: true)
                for peak: Float in [0.02, 0.2, 0.08, 0.3, 0.05] { indicator.update(peak: peak) }
                indicator.update(preview: "我昨天讀《奧德賽》和《鼠疫》")
                try await wait(0.1)
                let window = CGWindowID(try #require(panel.windowNumber))
                let listed = CGWindowListCopyWindowInfo([.optionIncludingWindow], window)
                let entry = try #require((listed as? [[String: Any]])?.first)
                #expect(entry[kCGWindowAlpha as String] as? Double == 1, "\(called)")

                if let (picture, margin) = try await photograph(panel, as: called) {
                    // The darkest and the lightest of the panel over a white page: its
                    // background is there, and something stands out on it.
                    let frame = try #require(panel.frame)
                    let scale = CGFloat(picture.pixelsWide) / (frame.width + 2 * margin)
                    func brightness(_ x: CGFloat, _ y: CGFloat) -> CGFloat {
                        picture.colorAt(
                            x: Int((margin + x) * scale), y: Int((margin + y) * scale))?
                            .usingColorSpace(.sRGB)?.brightnessComponent ?? 1
                    }
                    let plain = brightness(frame.width - 24, frame.height / 2)
                    #expect(plain < 0.99, "\(called): the panel is not in the photograph")
                    let words = stride(from: CGFloat(52), to: 180, by: 0.5).flatMap { x in
                        stride(from: CGFloat(14), to: 30, by: 0.5).map { brightness(x, $0) }
                    }
                    let contrast = (words.max() ?? 0) - (words.min() ?? 0)
                    print("\(called): plain \(plain), contrast round the words \(contrast)")
                    // No harder to read than on a panel that nothing shows through.
                    if transparency == 0 { solid = contrast }
                    #expect(contrast > 0 && contrast >= solid, "\(called): the words are lost")
                }
                _ = try await photograph(panel, as: "\(called)-over-writing", overWriting: true)
                indicator.hide()
            }
        }
    }

    /// The ring stands over whatever was pressed, and the press's drags and release must
    /// reach that and not the ring: it takes no mouse and no focus.
    @Test(
        "the ring by the pointer takes no click and no focus, and stands beside the press",
        .enabled(if: OnScreenTests.isAsked))
    func pointerRing() async throws {
        _ = NSApplication.shared
        let front = NSWorkspace.shared.frontmostApplication?.processIdentifier
        let ring = PointerRing()
        defer { ring.hide() }
        let screen = try #require(NSScreen.main)
        let pointer = NSPoint(x: screen.frame.midX, y: screen.frame.midY)

        ring.show(at: pointer, heldFor: 0.8, of: 3)
        try await wait(0.3)
        #expect(ring.isVisible)
        #expect(ring.frame == PointerRing.frame(beside: pointer, within: screen.frame))
        let window = try #require(ring.windowNumber.flatMap { NSApp.window(withWindowNumber: $0) })
        #expect(window.ignoresMouseEvents)
        #expect(window.level == .popUpMenu)
        #expect(NSApp.keyWindow == nil)
        #expect(!NSApp.isActive)
        #expect(NSWorkspace.shared.frontmostApplication?.processIdentifier == front)

        let frame = try #require(ring.frame)
        let around = frame.insetBy(dx: -20, dy: -20)
        let page = page(behind: around)
        defer { page.orderOut(nil) }
        try await wait(0.25)
        _ = photograph(around, as: "onscreen-ring-filling")
        ring.hide()
        #expect(!ring.isVisible)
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
        _ = try await photograph(results.panel, as: "onscreen-result")

        // It leaves by itself: a moment for a result that went where it should.
        try await wait(ResultPanel.stay(for: .inserted) + 0.3)
        #expect(!results.panel.isVisible)
    }

    /// The history window is the opposite of a panel: it is asked for and typed in, so in
    /// the app it comes forward and takes the keyboard. Here it is shown without that,
    /// so that the test does not take the keyboard from whoever is at the machine, and
    /// what is checked is what no drawing shows: the size the real window opened at and
    /// what is in it.
    @Test(
        "the history window opens at its size with its sentences in it",
        .enabled(if: OnScreenTests.isAsked))
    func history() async throws {
        _ = NSApplication.shared
        let front = NSWorkspace.shared.frontmostApplication?.processIdentifier
        let model = HistoryModel()
        model.entries = try HistorySamples.history().entries
        let history = HistoryWindow(model: model)
        defer { history.close() }

        history.show(takingTheKeyboard: false)
        try await wait(0.6)

        #expect(history.isVisible)
        let window = try #require(history.window)
        let content = window.contentRect(forFrameRect: window.frame).size
        #expect(content.width == HistoryView.width)
        #expect(content.height == 620)
        #expect(NSApp.keyWindow == nil)
        #expect(NSWorkspace.shared.frontmostApplication?.processIdentifier == front)

        // Above the white page for the photograph, which an ordinary window is not.
        window.level = .floating
        let around = window.frame.insetBy(dx: -30, dy: -30)
        let page = page(behind: around)
        defer { page.orderOut(nil) }
        try await wait(0.3)
        _ = photograph(around, as: "onscreen-history")
    }
}
