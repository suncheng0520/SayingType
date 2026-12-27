import Foundation

/// What the round button that listens shows: the app's own, and the one in the middle of
/// the keyboard.
///
/// **One definition for both**, at the user's word on 2026-12-27, who asked for the
/// keyboard's button in the app's colours. `PhoneDictation.face` and `KeyDictation.face`
/// say which of these four a button shows, and `iOS/Shared/RoundFace.swift`, which both
/// programs compile, draws it. A colour or a symbol changed here or there changes in both.
///
/// **Red means the microphone is open, and nothing else is red.** A button that has been
/// pressed and whose microphone has not answered is grey with a spinner: the keyboard's
/// used to turn red at the press, about a fifth of a second before the microphone was
/// open, and the colour is what a person goes by to begin speaking.
///
/// A value with no colour of the screen's in it, so that it is tested without one.
public struct ButtonFace: Equatable, Sendable {

    public enum Colour: Equatable, Sendable {
        /// The accent colour: a press begins a recording.
        case accent
        /// A press begins nothing, or something is under way that is not listening.
        case grey
        /// The microphone is open.
        case red
    }

    public enum Glyph: Equatable, Sendable {
        case microphone
        case stop
        /// Something is under way: drawn as the system's spinner.
        case busy
    }

    public let colour: Colour
    public let glyph: Glyph

    /// A press begins a recording.
    public static let ready = ButtonFace(colour: .accent, glyph: .microphone)
    /// A press begins nothing: the engine is not ready, or the app is not standing by.
    public static let notReady = ButtonFace(colour: .grey, glyph: .microphone)
    /// The microphone has been asked for and has not answered, or the sentence is being
    /// written.
    public static let busy = ButtonFace(colour: .grey, glyph: .busy)
    /// The microphone is open, and a press ends the recording.
    public static let listening = ButtonFace(colour: .red, glyph: .stop)

    /// The glyph's name among the system's symbols, or nil for the spinner.
    public var symbol: String? {
        switch glyph {
        case .microphone: "mic.fill"
        case .stop: "stop.fill"
        case .busy: nil
        }
    }
}
