import Foundation
import Testing

@testable import SayingTypePhone

@Suite("What the keyboard says under its button: two short lines at the most")
struct KeyWordsTests {

    private static let remarks: [KeyDictation.Remark] = [
        .notStandingBy, .noAnswer, .refused, .appWentQuiet, .noSentence, .notInTime,
        .cameTooLate, .couldNotType, .appDidNotOpen, .appIsBusy,
    ]

    /// Every line the keyboard can show under its button.
    private static var everything: [String] {
        remarks.flatMap { remark in
            [true, false].map { KeyWords.line(for: remark, canReadApp: $0) }
        } + [KeyWords.didNotBegin]
    }

    /// How wide a line is, in characters of Chinese: a Latin letter is a little over
    /// half of one and a space a third.
    private static func width(_ line: Substring) -> Double {
        line.unicodeScalars.reduce(0) { sum, scalar in
            if scalar == " " { return sum + 0.3 }
            return sum + (scalar.isASCII ? 0.6 : 1)
        }
    }

    @Test("every remark is covered here")
    func covered() {
        // A new case does not compile until it is given words; this holds the list above
        // to the same cases.
        for remark in Self.remarks {
            switch remark {
            case .notStandingBy, .noAnswer, .refused, .appWentQuiet, .noSentence, .notInTime,
                .cameTooLate, .couldNotType, .appDidNotOpen, .appIsBusy:
                break
            }
        }
        #expect(Set(Self.remarks.map { "\($0)" }).count == 10)
    }

    @Test("nothing is longer than two lines", arguments: everything)
    func twoLines(words: String) {
        #expect(!words.isEmpty)
        #expect(words.split(separator: "\n", omittingEmptySubsequences: false).count <= 2)
        #expect(!words.hasPrefix("\n"))
        #expect(!words.hasSuffix("\n"))
    }

    @Test("no line is wider than eleven characters of Chinese", arguments: everything)
    func narrow(words: String) {
        // The room between the two columns of keys on the narrowest phone, a display
        // 320 points across, is 152 points, and the words are 13 points high.
        for line in words.split(separator: "\n") {
            #expect(Self.width(line) <= 11)
        }
    }

    @Test("nothing ends in a full stop or says please")
    func plain() {
        for words in Self.everything {
            #expect(!words.contains("。"))
            #expect(!words.contains("請"))
        }
    }

    @Test("without Full Access the line names it, and not the app's switch")
    func fullAccess() {
        let without = KeyWords.line(for: .notStandingBy, canReadApp: false)
        let with = KeyWords.line(for: .notStandingBy, canReadApp: true)
        #expect(without.contains("允許完整取用"))
        #expect(!without.contains("鍵盤待命"))
        #expect(with.contains("鍵盤待命"))
        #expect(!with.contains("允許完整取用"))
        // Said only in a field of the app's own: whoever reads it is already there.
        #expect(!with.contains("SayingType"))
    }

    @Test("what else went wrong is said the same with Full Access and without")
    func theRestDoesNotDepend() {
        for remark in Self.remarks where remark != .notStandingBy {
            #expect(
                KeyWords.line(for: remark, canReadApp: true)
                    == KeyWords.line(for: remark, canReadApp: false))
        }
    }

    @Test("a sentence that was recognised and not typed is said to be in the app")
    func whereTheSentenceIs() {
        for remark in [KeyDictation.Remark.cameTooLate, .couldNotType] {
            #expect(KeyWords.line(for: remark, canReadApp: true).contains("句子在 SayingType 裡"))
        }
        // One that may never have been recognised is not said to be anywhere.
        #expect(!KeyWords.line(for: .notInTime, canReadApp: true).contains("句子在"))
        #expect(!KeyWords.line(for: .noSentence, canReadApp: true).contains("SayingType"))
    }

    // MARK: - What a screen reader calls the button

    private let press = UUID()
    private let noon = Date(timeIntervalSinceReferenceDate: 800_000_000)

    private func app(_ doing: StandbyState.Doing, for press: UUID? = nil) -> StandbyState {
        StandbyState(date: noon, standing: true, doing: doing, press: press)
    }

    @Test("the button has a name for each thing it can be doing")
    func buttonNames() {
        var key = KeyDictation()
        #expect(KeyWords.button(key) == "開始說話，現在不能用")
        _ = key.appSaid(app(.idle), age: 0, at: noon)
        #expect(KeyWords.button(key) == "開始說話")
        _ = key.pressed(at: noon, press: press)
        #expect(KeyWords.button(key) == "麥克風啟動中")
        _ = key.appSaid(app(.listening, for: press), age: 0, at: noon.addingTimeInterval(0.2))
        #expect(KeyWords.button(key) == "結束說話")
        _ = key.pressed(at: noon.addingTimeInterval(5))
        #expect(KeyWords.button(key) == "辨識中")
        _ = key.looked(answers: nil, isOnScreen: true, at: noon.addingTimeInterval(12))
        #expect(key.phase == .gaveUp(press))
        #expect(KeyWords.button(key) == "開始說話")
    }

    @Test("where a press is a trip the button says so, to whoever cannot see the screen change")
    func buttonNamesOfATrip() throws {
        var key = KeyDictation()
        key.field(allowsTrip: true)
        #expect(KeyWords.button(key) == "開始說話，會先打開 SayingType 再回來")
        _ = key.pressed(at: noon, press: press)
        #expect(KeyWords.button(key) == "正在打開 SayingType")
        _ = key.openingFailed()
        #expect(KeyWords.line(for: try #require(key.remark), canReadApp: true).contains("再按一次"))
    }

    @Test("a trip that came to nothing says what to do, and never where to go")
    func tripLines() {
        // Not "go to SayingType": the press was the way there.
        #expect(KeyWords.line(for: .appDidNotOpen, canReadApp: true) == "SayingType 沒有打開\n再按一次")
        #expect(KeyWords.line(for: .appIsBusy, canReadApp: true) == "SayingType 正在忙\n等一下再按")
    }
}
