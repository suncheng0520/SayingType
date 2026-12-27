import Testing

@testable import SayingTypePhone

@Suite("The round button's four faces, which the app and the keyboard share")
struct ButtonFaceTests {

    private let all: [ButtonFace] = [.ready, .notReady, .busy, .listening]

    @Test("each face is its own colour and glyph")
    func each() {
        #expect(ButtonFace.ready == ButtonFace(colour: .accent, glyph: .microphone))
        #expect(ButtonFace.notReady == ButtonFace(colour: .grey, glyph: .microphone))
        #expect(ButtonFace.busy == ButtonFace(colour: .grey, glyph: .busy))
        #expect(ButtonFace.listening == ButtonFace(colour: .red, glyph: .stop))
    }

    @Test("only an open microphone is red, and only it shows a stop")
    func redIsListening() {
        for face in all where face != .listening {
            #expect(face.colour != .red)
            #expect(face.glyph != .stop)
        }
    }

    @Test("only a press that begins a recording has the accent colour")
    func accentIsReady() {
        for face in all where face != .ready {
            #expect(face.colour != .accent)
        }
    }

    @Test("the symbols are the system's, and the spinner is none of them")
    func symbols() {
        #expect(ButtonFace.ready.symbol == "mic.fill")
        #expect(ButtonFace.notReady.symbol == "mic.fill")
        #expect(ButtonFace.listening.symbol == "stop.fill")
        #expect(ButtonFace.busy.symbol == nil)
    }
}
