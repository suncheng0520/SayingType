import SwiftUI

/// SayingType on a phone: one screen with one button, and a keyboard that comes with it.
///
/// The app is where things are heard and decided. Typing into other apps is the
/// keyboard's, in `Keyboard/`, because a keyboard is the only thing iOS lets put text at
/// another app's cursor; and a keyboard may not listen, so its microphone key asks this
/// app, which stands by behind a small window when a person switches that on.
///
/// **The app has an address, and the address means nothing.** The keyboard opens the
/// app by it for a trip (`Trip`), which is the only way a keyboard has of bringing its
/// app to the front; and any program on the phone can open it too. So it is one more
/// "look": what the app acts on for the keyboard is a request in the folder the two
/// share, and nothing else, and what an address says after its name is not read.
@main
struct SayingTypePhoneApp: App {
    @State private var model = DictationModel()
    @Environment(\.scenePhase) private var scenePhase

    var body: some Scene {
        WindowGroup {
            DictationScreen(model: model)
                .task { await model.start() }
                .onOpenURL { _ in model.addressOpened() }
        }
        .onChange(of: scenePhase) { _, phase in
            switch phase {
            case .background: model.leftTheScreen()
            case .active: model.returnedToScreen()
            // Neither here nor there: the system's own questions, the app switcher, and
            // the moment of leaving. Nothing ends for it; the keyboard is told that the
            // app is no longer the one in front.
            case .inactive: model.isCovered()
            @unknown default: break
            }
        }
    }
}
