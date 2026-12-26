import Foundation
import Observation
import SayingTypePhone
import os

/// What the keyboard shows and what its keys do.
///
/// The keyboard is a program of its own with very little memory, so it holds nothing of
/// the text pipeline: no dictionary, no rules, no engine. And it may not listen: the
/// system refuses a keyboard the microphone (`docs/measurements.md` section 52). So its
/// one large key asks the app, which is standing by behind its small window, to listen,
/// and types the sentence the app leaves in answer. What a press means and which
/// sentence is typed is `KeyDictation`'s to say; this carries it out. Besides that it has
/// the few keys without which a keyboard is a trap: the next keyboard, a space, a delete
/// and a return.
///
/// **It reads nothing of what is typed around it.** It asks the text field for no context
/// before or after the cursor, and it sends nothing anywhere: there is no network code in
/// it, with Full Access or without. **It has nothing that opens an app**: with the app
/// not standing by the key does nothing and a line says where to switch that on.
///
/// **It keeps no record.** Nothing is written when it comes up. What it writes, in the
/// folder it shares with the app, is a request with no word in it and the time it was
/// last on the screen, and only while a sentence is in hand. Its log lines are counts and
/// codes.
@MainActor
@Observable
final class KeyboardModel {

    private static let log = Logger(subsystem: "dev.sayingtype.SayingType", category: "keyboard")

    /// Whether the person has allowed Full Access, as the system reports it.
    var hasFullAccess = false
    /// Whether the system wants this keyboard to draw the key that changes keyboard.
    var needsGlobe = true
    private(set) var dictation = KeyDictation()
    /// A request that could not be written, said until the next press.
    private(set) var failure: String?

    /// Set by the controller, which is the one that can reach the text field.
    @ObservationIgnored var insert: (String) -> Void = { _ in }
    @ObservationIgnored var deleteBackward: () -> Void = {}
    @ObservationIgnored var nextKeyboard: () -> Void = {}
    /// Whether the keyboard is in a window.
    @ObservationIgnored var isOnScreen: () -> Bool = { true }

    @ObservationIgnored private var folder = SharedContainer.directory()
    @ObservationIgnored private var clock: Timer?
    @ObservationIgnored private var isWatching = false

    private var signal: KeySignal? { folder.map { KeySignal(directory: $0) } }
    private var store: HandoffStore? { folder.map { HandoffStore(directory: $0) } }

    /// The one line above the keys: what a person must be told and the app's window
    /// cannot say. Nil when all is well.
    var line: String? {
        if let failure { return failure }
        guard let remark = dictation.remark else { return nil }
        if remark == .notStandingBy, !hasFullAccess || folder == nil {
            // Without it the keyboard cannot read whether the app stands by at all.
            return "要先打開「允許完整取用」，麥克風鍵才叫得到 SayingType。"
        }
        return Self.words(for: remark)
    }

    // MARK: - Coming and going

    /// The keyboard came up.
    func appeared() {
        folder = SharedContainer.directory()
        if !isWatching {
            isWatching = true
            KeySignal.watch(.state) { [weak self] in
                MainActor.assumeIsolated { self?.look() }
            }
        }
        // A sentence both programs lost track of goes here, unread, if it is old.
        _ = store?.waiting()
        look()
        clock?.invalidate()
        let timer = Timer(timeInterval: 0.5, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.tick() }
        }
        RunLoop.main.add(timer, forMode: .common)
        clock = timer
    }

    /// The keyboard went away.
    func disappeared() {
        clock?.invalidate()
        clock = nil
        leftTheField()
    }

    /// The field is no longer in front of anybody: the keyboard went, or the app it is
    /// in left the front.
    func leftTheField() {
        failure = nil
        apply(dictation.leftTheField())
    }

    // MARK: - The key

    func pressMicrophone() {
        failure = nil
        // Judged on what the app says now, not half a second ago.
        hearApp(at: Date())
        apply(dictation.pressed(at: Date()))
    }

    private func tick() {
        apply(dictation.tick(isOnScreen: isOnScreen(), at: Date()))
        look()
    }

    /// Reads what the app says of itself and then, if a sentence of this keyboard's may
    /// be there, looks for it. **In that order**: the app leaves a sentence before it
    /// says it is idle, so that idle with nothing waiting means that none is coming.
    private func look() {
        let now = Date()
        hearApp(at: now)
        guard dictation.looksForSentence else { return }
        let answers = store?.waiting(at: now)?.answers
        apply(dictation.looked(answers: answers, isOnScreen: isOnScreen(), at: now))
    }

    private func hearApp(at now: Date) {
        let said = signal?.state(at: now)
        apply(dictation.appSaid(said?.state, age: said?.age ?? 0, at: now))
    }

    private func apply(_ effects: [KeyDictation.Effect]) {
        for effect in effects {
            switch effect {
            case .ask(let what, let press):
                ask(what, press)
            case .sayThere:
                signal?.sayThere()
            case .type(let press):
                type(answering: press)
            case .remove:
                let isGone = store?.clear() ?? false
                Self.log.notice(
                    "a sentence that came too late was not typed; removed: \(isGone ? "yes" : "no", privacy: .public)"
                )
            }
        }
    }

    private func ask(_ what: KeyRequest.What, _ press: UUID) {
        guard let signal else {
            if what == .start { failure = "讀不到和 SayingType 共用的資料夾，沒有開始。" }
            return
        }
        do {
            try signal.ask(what, id: press)
            KeySignal.post(.request)
        } catch {
            let code = (error as NSError).code
            Self.log.error(
                "a request to \(what.rawValue, privacy: .public) could not be written: \(code, privacy: .public)"
            )
            if what == .start { failure = "寫不進和 SayingType 共用的資料夾，沒有開始。" }
        }
    }

    /// Types the sentence that answers this press, once. Looked at again before it is
    /// taken, so that taking never removes a sentence that is not this press's.
    private func type(answering press: UUID) {
        guard let store, store.waiting()?.answers == press else {
            dictation.couldNotType(isStuck: false)
            return
        }
        switch store.take() {
        case .sentence(let handoff) where handoff.answers == press:
            insert(handoff.text)
            Self.log.notice(
                "the sentence that answered the key was typed, \(handoff.text.count) characters")
        case .sentence, .nothing:
            dictation.couldNotType(isStuck: false)
        case .stuck:
            // Typed now, it would be typed again at every look.
            dictation.couldNotType(isStuck: true)
            Self.log.error("the waiting sentence could not be removed, and was not typed")
        }
    }

    // MARK: - Words

    static func words(for remark: KeyDictation.Remark) -> String {
        switch remark {
        case .notStandingBy: "SayingType 沒有在待命。到 SayingType 打開「鍵盤待命」再回來。"
        case .noAnswer: "SayingType 沒有回應。到 SayingType 打開「鍵盤待命」再回來。"
        case .refused: "SayingType 打不開麥克風，這一句沒有錄到。"
        case .appWentQuiet: "SayingType 沒有回應了，這一句沒有打進去。"
        case .noSentence: "沒有聽到內容。"
        case .notInTime: "沒有等到句子。有辨識出來的話，它在 SayingType 裡。"
        case .cameTooLate: "句子來得太晚，沒有打進去。它在 SayingType 裡。"
        case .couldNotType: "句子拿不出來，沒有打進去。它在 SayingType 裡。"
        }
    }
}
