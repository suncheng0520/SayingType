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
    /// app that is not standing by, seen from a field of its own, `noaccess` for no
    /// Full Access, or one of the things that can go wrong: `noAnswer`, `refused`,
    /// `quiet`, `noSentence`, `notInTime`, `tooLate`, `couldNotType`, `failure`. Of a
    /// trip: `trip` for a button that would make one, `opening` for the moment after
    /// the press, `taken` for a keyboard that took the recording, `noApp` for an app
    /// that did not come and `busy` for one with a sentence in hand. `SayingTypeDemoKeySeconds` is how long it
    /// has been listening, and the clock stands still there so that a photograph taken
    /// a second later says the same. `SayingTypeDemoKeyGlobe YES` draws the globe on a
    /// phone where the system would.
    ///
    /// **For a film of the ring that follows the voice**, `SayingTypeDemoKeyLevels` is
    /// what the app would say of the loudness, one number for every twentieth of a
    /// second, with commas between: `0.12,0,0.2,…`. It is played round and round, and
    /// the clock under the button runs. No microphone is asked for: the numbers are
    /// made beforehand from a recording, by whoever makes the film.
    ///
    /// **Each state is reached by the calls that reach it on a phone**: a press, what
    /// the app would say, a look in the folder. Nothing here sets a phase by hand, so
    /// what is photographed is what `KeyDictation` shows for it. Shown this way the
    /// keyboard watches nothing, asks nothing and runs no clock. **The ring is moved by
    /// the calls that move it on a phone as well**: the numbers are said where an app
    /// would say them, in a file of the keyboard's own that it maps a second time to
    /// read, and from there on nothing knows that it is a film (`Voice`).
    struct KeyboardDemo {
        /// `SayingTypeDemoFullAccess YES`: a simulator says Full Access is off, opens
        /// the app and shares the folder all the same, so that nothing of a trip could
        /// be tried there otherwise.
        static var pretendsFullAccess: Bool {
            UserDefaults.standard.bool(forKey: "SayingTypeDemoFullAccess")
        }

        var dictation: KeyDictation
        var canReadApp = true
        var failure: String?
        /// The moment the clock under the button is read at.
        var now: Date
        var showsGlobe = false
        /// What the app would say of the loudness, every twentieth of a second. Empty
        /// for a photograph, where the ring is at rest.
        var levels: [Float] = []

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
            demo.levels = (defaults.string(forKey: "SayingTypeDemoKeyLevels") ?? "")
                .split(separator: ",").compactMap { Float($0) }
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
            case "trip":
                key.field(allowsTrip: true)
            case "opening":
                key.field(allowsTrip: true)
                _ = key.pressed(at: now, press: press)
            case "taken":
                key.field(allowsTrip: true)
                let waits = StandbyState(
                    date: now, standing: true, doing: .listening, press: press,
                    awaits: StandbyState.Awaited(since: began), inFront: false)
                _ = key.appSaid(waits, age: 0, at: now)
                _ = key.lookedForTrip(isOnScreen: true, host: nil, at: now)
            case "noApp":
                key.field(allowsTrip: true)
                _ = key.pressed(at: began, press: press)
                _ = key.openingFailed()
            case "busy":
                key.field(allowsTrip: true)
                let busy = StandbyState(
                    date: now, standing: false, doing: .recognising, press: UUID())
                _ = key.appSaid(busy, age: 0, at: now)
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

        /// The app's part in a film: says a loudness every twentieth of a second, as
        /// the app's clock does while it listens, into a folder of the keyboard's own.
        @MainActor
        final class Voice {
            let folder = FileManager.default.temporaryDirectory
                .appendingPathComponent("demo-voice", isDirectory: true)
            private var line: LoudnessLine?
            private var clock: Timer?
            private var next = 0

            init(levels: [Float]) {
                line = LoudnessLine.speaker(in: folder)
                let timer = Timer(timeInterval: 0.05, repeats: true) { [weak self] _ in
                    MainActor.assumeIsolated {
                        guard let self, !levels.isEmpty else { return }
                        let level = levels[self.next % levels.count]
                        self.next += 1
                        self.line?.say(Loudness(level, at: ProcessInfo.processInfo.systemUptime))
                    }
                }
                RunLoop.main.add(timer, forMode: .common)
                clock = timer
            }

            func stop() {
                clock?.invalidate()
                clock = nil
                line?.end()
                line = nil
            }
        }
    }
#endif
