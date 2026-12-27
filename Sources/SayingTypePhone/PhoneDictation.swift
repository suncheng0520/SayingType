import Foundation

/// What a tap on the phone's one button means, and what the microphone's answers and the
/// clock do to a recording.
///
/// On the Mac a key is held while speaking. A thumb held on glass for a paragraph is worse
/// than that, so here a tap begins and a tap ends, the way a recording begun with the
/// mouse goes on with nothing held.
///
/// **What was said is not thrown away by anything but the person.** A second tap while
/// the microphone is still opening ends a recording that heard nothing, which is nothing
/// lost. Once it is listening, the limit and an interruption, a telephone call or the app
/// leaving the screen, both end it and recognise what was heard. What is done when the
/// app's leaving stops the engine as well is `Absence`'s to say.
///
/// A value type with no clock, no microphone and no engine, so that every ordering of
/// taps and answers can be tested without a phone.
public struct PhoneDictation: Equatable, Sendable {

    public enum Phase: Equatable, Sendable {
        case idle
        /// The microphone has been asked for and has not answered.
        case opening
        /// The microphone is listening.
        case listening
        /// The recording has ended and the engine has it.
        case recognising
    }

    public enum Effect: Equatable, Sendable {
        /// Ask for the microphone. Answered with `microphoneAnswered`, carrying the same
        /// number, so that the answer to an opening that was given up is not taken for
        /// the answer to the one begun after it.
        case openMicrophone(take: Int)
        /// Close the microphone and keep nothing of what it heard.
        case discardRecording
        /// Close the microphone and recognise what it heard. Answered with
        /// `recognitionEnded`.
        case finishRecording
        case say(Remark)
    }

    public enum Remark: Equatable, Sendable {
        /// The engine is not ready, so a recording could not be recognised.
        case engineNotReady
        /// The microphone would not open.
        case microphoneRefused
        /// The recording was as long as one may be. What was said after it was not heard.
        case limitReached
        /// Something else took the microphone, and the recording ended there.
        case interrupted
    }

    /// The longest recording, in seconds: the Mac's two minutes until a person can choose.
    public static let usualLimit: TimeInterval = 120

    public private(set) var phase: Phase = .idle
    /// Which opening of the microphone is the live one.
    public private(set) var take = 0

    public init() {}

    /// The button was tapped.
    ///
    /// - Parameter engineIsReady: whether a recording made now could be recognised.
    public mutating func tap(engineIsReady: Bool) -> [Effect] {
        switch phase {
        case .idle:
            guard engineIsReady else { return [.say(.engineNotReady)] }
            phase = .opening
            take += 1
            return [.openMicrophone(take: take)]
        case .opening:
            // Changed their mind before anything was heard.
            phase = .idle
            return [.discardRecording]
        case .listening:
            phase = .recognising
            return [.finishRecording]
        case .recognising:
            // The last sentence is still on its way. A recording begun now would have
            // nowhere to go, and the button says so by not answering.
            return []
        }
    }

    /// The microphone is listening, or has refused.
    ///
    /// The answer to an opening that was given up means nothing: whatever gave it up has
    /// already said to close the microphone.
    public mutating func microphoneAnswered(take: Int, opened: Bool) -> [Effect] {
        guard take == self.take, phase == .opening else { return [] }
        guard opened else {
            phase = .idle
            return [.say(.microphoneRefused)]
        }
        phase = .listening
        return []
    }

    /// The recording is as long as one may be.
    public mutating func limitReached() -> [Effect] {
        guard phase == .listening else { return [] }
        phase = .recognising
        return [.finishRecording, .say(.limitReached)]
    }

    /// Something took the microphone away: a telephone call, another app, or this one
    /// leaving the screen.
    public mutating func interrupted() -> [Effect] {
        switch phase {
        case .opening:
            phase = .idle
            return [.discardRecording, .say(.interrupted)]
        case .listening:
            phase = .recognising
            return [.finishRecording, .say(.interrupted)]
        case .idle, .recognising:
            return []
        }
    }

    /// The engine has answered, with text, with nothing or with an error.
    public mutating func recognitionEnded() {
        guard phase == .recognising else { return }
        phase = .idle
    }

    /// Whether a tap would do anything, for the button to show.
    public var acceptsTap: Bool { phase != .recognising }

    /// What the button shows. The keyboard's button shows the same four faces for the
    /// same four things; see `ButtonFace`.
    ///
    /// - Parameter engineIsReady: whether a recording made now could be recognised.
    public func face(engineIsReady: Bool) -> ButtonFace {
        switch phase {
        case .idle: engineIsReady ? .ready : .notReady
        case .opening, .recognising: .busy
        case .listening: .listening
        }
    }

    /// How long a recording has gone on, as the clock by the button says it, and in the
    /// last quarter of a minute how long is left. The app's and the keyboard's are both
    /// this.
    public static func clock(_ elapsed: TimeInterval, of limit: TimeInterval) -> String {
        let left = Int((limit - elapsed).rounded(.up))
        if left <= 15 { return "還剩 \(max(0, left)) 秒" }
        let seconds = Int(max(0, elapsed))
        return String(format: "%d:%02d", seconds / 60, seconds % 60)
    }
}
