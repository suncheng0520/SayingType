import Testing

@testable import SayingTypePlatform

@Suite("Choosing a microphone")
struct MicrophoneChoiceTests {

    private let display = InputDevice(
        deviceID: 79, uid: "display-microphone", name: "Display Microphone", transport: .usb)
    private let headphones = InputDevice(
        deviceID: 97, uid: "headphones", name: "Headphones", transport: .bluetooth)

    @Test("with nothing chosen, the system decides")
    func nothingChosen() {
        #expect(
            MicrophoneChoice.resolve(uid: nil, among: [display, headphones]) == .systemDefault)
        #expect(MicrophoneChoice.resolve(uid: "", among: [display]) == .systemDefault)
    }

    @Test("the chosen device is used when it is connected")
    func chosenAndConnected() {
        #expect(
            MicrophoneChoice.resolve(uid: "display-microphone", among: [headphones, display])
                == .device(display))
    }

    /// Core Audio renumbers a device when it is reconnected. The choice is kept by the
    /// device's own identifier, so it finds the device under its new number.
    @Test("a reconnected device is found under its new number")
    func reconnected() {
        let again = InputDevice(
            deviceID: 142, uid: "display-microphone", name: "Display Microphone",
            transport: .usb)
        #expect(
            MicrophoneChoice.resolve(uid: "display-microphone", among: [headphones, again])
                == .device(again))
    }

    @Test("a chosen device that is not connected is said to be missing, not forgotten")
    func chosenAndMissing() {
        #expect(
            MicrophoneChoice.resolve(uid: "display-microphone", among: [headphones])
                == .missing(uid: "display-microphone"))
        #expect(
            MicrophoneChoice.resolve(uid: "display-microphone", among: [])
                == .missing(uid: "display-microphone"))
    }
}
