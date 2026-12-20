import AVFoundation
import Foundation

/// The sound that says "now": the microphone is listening, and what is said next is kept.
///
/// The indicator says the same thing, and it is not enough. Someone dictating is looking at
/// what they are writing, not at the bottom of the screen, and the half second a microphone
/// takes to open is exactly long enough to start a sentence in. A sound is the one signal
/// that reaches a person who is not looking.
///
/// It is a system sound, and the shortest of them: 40 ms from start to silence, where the
/// others run from 110 ms to most of a second.
///
/// **It is played when listening begins, not before it, and so it is in the recording.**
/// Through a display's loudspeakers it reached that display's microphone 0.22 s after it
/// was asked for. Waiting for it to pass before keeping anything would mean dropping a
/// quarter of a second in which somebody who knows the rhythm is already speaking, and the
/// first word of a sentence is the one thing this exists to protect. Leaving it in costs
/// nothing that could be measured: followed by silence, both engines still wrote nothing,
/// and followed by a sentence, or laid over the start of one, they wrote what they wrote
/// without it (`docs/measurements.md` section 30).
///
/// Two more are for the end of a recording that has gone on as long as one may. The same
/// sound twice says that the end is near. It is in the recording as well, so it is the short
/// one again, and it changed nothing either (section 48). A longer one, unlike the others,
/// says that the recording has ended, and is asked for once it has.
///
/// Loading the sound and starting it both wait for the output device, 20 ms and 30 to
/// 60 ms when measured, so both are done on a queue of its own and neither is waited for.
public final class CueSound: @unchecked Sendable {

    public enum Meaning: Sendable {
        /// What is said from now on is kept.
        case listening
        /// The recording is about to reach its limit.
        case nearLimit
        /// It has, and what is said from now on is not kept.
        case atLimit

        var file: URL {
            let name = self == .atLimit ? "Glass" : "Tink"
            return URL(fileURLWithPath: "/System/Library/Sounds/\(name).aiff")
        }

        var repeats: Int { self == .nearLimit ? 1 : 0 }
    }

    private let meaning: Meaning
    private let queue = DispatchQueue(label: "dev.sayingtype.cue", qos: .userInteractive)
    /// Touched only on `queue`.
    private var player: AVAudioPlayer?

    public init(_ meaning: Meaning = .listening) {
        self.meaning = meaning
    }

    /// Loads the sound and readies the output, so that `play` is heard when it is asked
    /// for and not a moment after. Harmless to call again. Never waits.
    public func prepare() {
        queue.async { [self] in
            ready()?.prepareToPlay()
        }
    }

    /// Plays it. Never waits, and says nothing if the sound cannot be loaded: a cue that
    /// is missing must not stop a recording.
    public func play() {
        queue.async { [self] in
            guard let player = ready() else { return }
            player.currentTime = 0
            player.play()
        }
    }

    private func ready() -> AVAudioPlayer? {
        if player == nil {
            player = try? AVAudioPlayer(contentsOf: meaning.file)
            player?.volume = 0.7
            player?.numberOfLoops = meaning.repeats
        }
        return player
    }
}
