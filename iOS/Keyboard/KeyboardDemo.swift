#if DEBUG && targetEnvironment(simulator)
    import Foundation
    import SayingTypePhone

    /// For photographing the keyboard in a simulator, where nothing presses the glass,
    /// the app cannot stand by and the two programs share no folder.
    ///
    /// **Compiled only into a debug build for a simulator**: a build for a phone has
    /// none of this file. The keyboard is a program the system starts, so it has no
    /// launch arguments; it is told through the simulator's own settings, which every
    /// program in it can read:
    ///
    ///     xcrun simctl spawn booted defaults write -g SayingTypeDemoKey listening
    ///     xcrun simctl spawn booted defaults write -g SayingTypeDemoKeySeconds 12
    ///     xcrun simctl spawn booted defaults delete -g SayingTypeDemoKey
    ///
    /// `SayingTypeDemoKey` is `ready`, `asking`, `listening`, `awaiting`, `off` for an
    /// app that is not standing by, `noaccess` for no Full Access, or one of the things
    /// that can go wrong: `noAnswer`, `refused`, `quiet`, `noSentence`, `notInTime`,
    /// `tooLate`, `couldNotType`, `failure`. `SayingTypeDemoKeySeconds` is how long it
    /// has been listening, and the clock stands still there so that a photograph taken
    /// a second later says the same. `SayingTypeDemoKeyGlobe YES` draws the globe on a
    /// phone where the system would.
    ///
    /// **Each state is reached by the calls that reach it on a phone**: a press, what
    /// the app would say, a look in the folder. Nothing here sets a phase by hand, so
    /// what is photographed is what `KeyDictation` shows for it. Shown this way the
    /// keyboard watches nothing, asks nothing and runs no clock.
    struct KeyboardDemo {
        var dictation: KeyDictation
        var canReadApp = true
        var failure: String?
        /// The moment the clock under the button is read at.
        var now: Date
        var showsGlobe = false

        static func asked() -> KeyboardDemo? {
            let defaults = UserDefaults.standard
            guard let name = defaults.string(forKey: "SayingTypeDemoKey") else { return nil }
            let now = Date()
            let began = now.addingTimeInterval(
                -max(0, defaults.double(forKey: "SayingTypeDemoKeySeconds")))
            let press = UUID()
            func app(_ doing: StandbyState.Doing, for press: UUID? = nil) -> StandbyState {
                StandbyState(date: now, standing: true, doing: doing, press: press)
            }

            var key = KeyDictation()
            var demo = KeyboardDemo(dictation: key, now: now)
            demo.showsGlobe = defaults.bool(forKey: "SayingTypeDemoKeyGlobe")
            let late = now.addingTimeInterval(KeyDictation.longestSentence + 1)

            func stand() { _ = key.appSaid(app(.idle), age: 0, at: began) }
            func ask() {
                stand()
                _ = key.pressed(at: began, press: press)
            }
            func listen() {
                ask()
                _ = key.appSaid(app(.listening, for: press), age: 0, at: began)
            }
            func stop() {
                listen()
                _ = key.pressed(at: now)
            }

            switch name {
            case "ready": stand()
            case "asking": ask()
            case "listening": listen()
            case "awaiting": stop()
            case "off": break
            case "noaccess": demo.canReadApp = false
            case "noAnswer":
                ask()
                _ = key.tick(
                    isOnScreen: true, at: began.addingTimeInterval(KeyDictation.longestAnswer + 1))
            case "refused":
                ask()
                _ = key.appSaid(app(.refused, for: press), age: 0, at: now)
            case "quiet":
                listen()
                _ = key.appSaid(nil, age: 0, at: now)
            case "noSentence":
                stop()
                _ = key.appSaid(app(.idle), age: 0, at: now)
                _ = key.looked(answers: nil, isOnScreen: true, at: now)
            case "notInTime":
                stop()
                _ = key.looked(answers: nil, isOnScreen: true, at: late)
            case "tooLate":
                stop()
                _ = key.looked(answers: press, isOnScreen: true, at: late)
            case "couldNotType":
                stand()
                key.couldNotType(isStuck: true)
            case "failure":
                stand()
                demo.failure = KeyWords.didNotBegin
            default: return nil
            }
            demo.dictation = key
            return demo
        }
    }
#endif
