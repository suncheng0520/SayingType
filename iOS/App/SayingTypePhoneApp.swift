import SwiftUI

/// SayingType on a phone: one screen with one button, and a keyboard that comes with it.
///
/// The app is where things are heard and decided. Typing into other apps is the
/// keyboard's, in `Keyboard/`, because a keyboard is the only thing iOS lets put text at
/// another app's cursor.
@main
struct SayingTypePhoneApp: App {
    @State private var model = DictationModel()
    @Environment(\.scenePhase) private var scenePhase

    var body: some Scene {
        WindowGroup {
            DictationScreen(model: model)
                .task { await model.start() }
        }
        .onChange(of: scenePhase) { _, phase in
            switch phase {
            case .background: model.leftTheScreen()
            case .active: model.returnedToScreen()
            // Neither here nor there: the system's own questions, the app switcher.
            default: break
            }
        }
    }
}
