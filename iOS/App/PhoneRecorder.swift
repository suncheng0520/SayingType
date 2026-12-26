import AVFoundation
import SayingTypeAudio
import SayingTypePhone

/// The phone's microphone, as the 16 kHz mono an engine takes.
///
/// A new `AVAudioEngine` for every recording, as on the Mac and for the reason found
/// there: an engine kept across a change of route remembers a format that is no longer
/// true. Everything that waits for the audio system happens on this type's own queue, in
/// the order asked, so the screen never waits for a microphone.
///
/// What is heard is held in memory until `finish` hands it over or `giveUp` drops it.
/// Nothing is written anywhere.
///
/// **The audio session has one kind, set at launch and never changed: one that may play
/// and record.** A recording makes it active and the end of a recording makes it
/// inactive, and that is all that is ever done to it. It was a record-only session, made
/// for each recording, until the app stood by behind a window: the system judges whether
/// such a window may stand against the kind of session the app has, and took the window
/// down 0.7 to 0.8 s after a record-only one went active, four times of four. With one kind
/// throughout it stood through both recordings that were tried; `docs/measurements.md`
/// section 56. Nothing is ever played.
///
/// **Every opening has a number, and one that was given up is never opened.** The
/// question to the person, the first time, can take as long as they like, and a tap that
/// gives the recording up meanwhile closes a microphone that is not open yet. Which
/// opening may happen and which microphone a giving-up closes is `MicrophoneOpenings`'s
/// to say, where it is tested without a phone.
final class PhoneRecorder: @unchecked Sendable {

    /// Why a recording did not begin. Codes and never words: what the audio system says
    /// about itself may name a device.
    enum Refusal: Error, Equatable {
        case notPermitted
        case session(Int)
        case noInput
        case cannotConvert
        case engine(Int)
        /// Given up before the microphone had answered. Nothing to tell anybody.
        case givenUp

        var kind: String {
            switch self {
            case .givenUp: "given up before it opened"
            case .notPermitted: "no permission"
            case .session(let code): "the audio session refused, \(code)"
            case .noInput: "no input"
            case .cannotConvert: "its format could not be converted"
            case .engine(let code): "the audio engine did not start, \(code)"
            }
        }
    }

    private let queue = DispatchQueue(label: "dev.sayingtype.phone.recorder")
    private let lock = NSLock()
    // Guarded by `lock`: written on the audio system's thread, read from the main one.
    private var samples: [Float] = []
    private var peak: Float = 0
    // Touched only on `queue`.
    private var engine: AVAudioEngine?
    private var openings = MicrophoneOpenings()

    /// Gives the audio session its one kind, and does not make it active: no microphone
    /// is open for it and nothing of anybody's is interrupted.
    ///
    /// - Returns: the system's code when it refused, nil otherwise.
    @discardableResult
    static func settleSession() -> Int? {
        let session = AVAudioSession.sharedInstance()
        if session.category == .playAndRecord, session.mode == .default { return nil }
        do {
            try session.setCategory(.playAndRecord, mode: .default)
            return nil
        } catch {
            return (error as NSError).code
        }
    }

    /// Asks for the microphone, the first time with the system's question, and listens.
    ///
    /// - Parameter take: this opening's number, larger than any before it.
    func begin(take: Int) async throws {
        guard await AVAudioApplication.requestRecordPermission() else {
            throw Refusal.notPermitted
        }
        try await withCheckedThrowingContinuation {
            (continuation: CheckedContinuation<Void, any Error>) in
            queue.async {
                do {
                    try self.open(take: take)
                    continuation.resume()
                } catch {
                    continuation.resume(throwing: error)
                }
            }
        }
    }

    /// Stops that opening, or keeps it from happening, and keeps nothing it heard. An
    /// opening begun after it is left alone.
    func giveUp(take: Int) async {
        await withCheckedContinuation { continuation in
            queue.async {
                if self.openings.giveUp(take) {
                    self.close()
                    _ = self.takeSamples()
                }
                continuation.resume()
            }
        }
    }

    /// Whether the microphone is still being read. It stops by itself when the way in
    /// changes, headphones put on or taken off.
    func isListening() async -> Bool {
        await withCheckedContinuation { continuation in
            queue.async { continuation.resume(returning: self.engine?.isRunning ?? false) }
        }
    }

    /// Stops listening and returns everything heard since `begin`.
    func finish() async -> [Float] {
        await withCheckedContinuation { continuation in
            queue.async {
                self.close()
                continuation.resume(returning: self.takeSamples())
            }
        }
    }

    /// The loudest sample since this was last asked, for the level on the screen.
    func recentPeak() -> Float {
        lock.withLock {
            let loudest = peak
            peak = 0
            return loudest
        }
    }

    private func open(take: Int) throws {
        // Before anything is touched: an engine that is running belongs to a later
        // opening than one that was given up.
        guard openings.mayOpen(take) else { throw Refusal.givenUp }
        // Whatever a recording before this one left.
        close()
        _ = takeSamples()

        // It has its kind since launch. Asked again here, which changes nothing when it
        // has, so that a recording never depends on what ran before it.
        if let code = Self.settleSession() { throw Refusal.session(code) }
        let session = AVAudioSession.sharedInstance()
        do {
            // A tap on the glass is the sound that says "now" here, and the system keeps
            // those quiet during a recording unless it is told otherwise.
            try? session.setAllowHapticsAndSystemSoundsDuringRecording(true)
            try session.setActive(true, options: .notifyOthersOnDeactivation)
        } catch {
            throw Refusal.session((error as NSError).code)
        }

        let engine = AVAudioEngine()
        let input = engine.inputNode
        let format = input.outputFormat(forBus: 0)
        guard format.channelCount > 0, format.sampleRate > 0 else {
            try? session.setActive(false, options: .notifyOthersOnDeactivation)
            throw Refusal.noInput
        }
        guard let resampler = AudioResampler(from: format) else {
            try? session.setActive(false, options: .notifyOthersOnDeactivation)
            throw Refusal.cannotConvert
        }
        input.installTap(onBus: 0, bufferSize: 4096, format: format) { [weak self] buffer, _ in
            let converted = resampler.resample(buffer)
            guard let self, !converted.isEmpty else { return }
            var loudest: Float = 0
            for sample in converted { loudest = max(loudest, abs(sample)) }
            self.lock.withLock {
                self.samples.append(contentsOf: converted)
                self.peak = max(self.peak, loudest)
            }
        }
        engine.prepare()
        do {
            try engine.start()
        } catch {
            input.removeTap(onBus: 0)
            try? session.setActive(false, options: .notifyOthersOnDeactivation)
            throw Refusal.engine((error as NSError).code)
        }
        self.engine = engine
        openings.opened(take)
    }

    private func close() {
        openings.closed()
        guard let engine else { return }
        engine.inputNode.removeTap(onBus: 0)
        engine.stop()
        self.engine = nil
        // So that whatever was playing before, in another app, is told it may go on, and
        // the orange dot goes out. The session keeps its kind.
        try? AVAudioSession.sharedInstance().setActive(
            false, options: .notifyOthersOnDeactivation)
    }

    private func takeSamples() -> [Float] {
        lock.withLock {
            let heard = samples
            samples = []
            peak = 0
            return heard
        }
    }
}
