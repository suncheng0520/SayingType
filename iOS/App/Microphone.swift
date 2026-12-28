import Foundation
import SayingTypePhone

/// What the app asks of whatever it listens with.
///
/// On a phone that is `PhoneRecorder`, which is as it was: it has these five and is
/// said to here, with no line of it changed. **In a simulator it is `NoMicrophone`,
/// always, with no switch that says otherwise**: a build for a simulator holds no way
/// to the microphone of the Mac it runs on, whatever is pressed in it and whatever
/// brings the app to the front. Until this there was only a rule for whoever ran one,
/// never to start a recording there; a trip (`Trip`) begins one with nobody pressing
/// anything in the app, and a rule is not enough for that.
protocol Microphone: Sendable {
    /// Asks for the microphone and listens. `take` is this opening's number.
    func begin(take: Int) async throws
    /// Stops that opening, or keeps it from happening, and keeps nothing it heard.
    func giveUp(take: Int) async
    /// Whether the microphone is still being read.
    func isListening() async -> Bool
    /// Stops listening and returns everything heard since `begin`.
    func finish() async -> [Float]
    /// The loudest sample since this was last asked.
    func recentPeak() -> Float
}

extension PhoneRecorder: Microphone {}

#if targetEnvironment(simulator)
    /// Listens to nothing. It answers as a microphone would, a fifth of a second
    /// after it is asked, and what it "heard" is silence as long as it was open, so
    /// that everything after the microphone is carried out as on a phone. The level
    /// it gives is made up, a slow swell, so that bars and a ring can be seen to move.
    ///
    /// It imports nothing that can record.
    final class NoMicrophone: Microphone, @unchecked Sendable {

        private let lock = NSLock()
        private var openings = MicrophoneOpenings()
        private var openedAt: TimeInterval?

        func begin(take: Int) async throws {
            try? await Task.sleep(for: .milliseconds(200))
            let opened = lock.withLock { () -> Bool in
                guard openings.mayOpen(take) else { return false }
                openings.opened(take)
                openedAt = ProcessInfo.processInfo.systemUptime
                return true
            }
            if !opened { throw PhoneRecorder.Refusal.givenUp }
        }

        func giveUp(take: Int) async {
            lock.withLock {
                if openings.giveUp(take) { openedAt = nil }
            }
        }

        func isListening() async -> Bool {
            lock.withLock { openedAt != nil }
        }

        func finish() async -> [Float] {
            let seconds = lock.withLock { () -> TimeInterval in
                defer { openedAt = nil }
                openings.closed()
                return openedAt.map { ProcessInfo.processInfo.systemUptime - $0 } ?? 0
            }
            return [Float](repeating: 0, count: Int(16_000 * min(max(seconds, 0), 300)))
        }

        func recentPeak() -> Float {
            let since = lock.withLock { openedAt }
            guard let since else { return 0 }
            let elapsed = ProcessInfo.processInfo.systemUptime - since
            return Float(0.12 + 0.1 * sin(elapsed * 4))
        }
    }
#endif
