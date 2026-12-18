import AVFoundation
import Foundation

/// Captures microphone audio and hands back 16 kHz mono float samples, which is the only
/// format the recognition engine accepts.
///
/// Two things make this the most delicate piece of platform code in the project.
///
/// The tap closure runs on Core Audio's realtime thread. It must not allocate more than it
/// has to, must never block, and must never touch Swift concurrency. So it does the smallest
/// possible job: convert the buffer and append it under a lock.
///
/// `AVAudioEngine`, `AVAudioConverter` and `AVAudioFormat` are classes with no `Sendable`
/// conformance, and the tap closure is called from a thread Swift knows nothing about. The
/// unchecked conformance below is not a shortcut around that. It is a claim that this type
/// does the synchronisation itself, and it does: every piece of mutable state is behind
/// `lock`, and the engine is only ever touched from `start` and `stop`, which the caller
/// serialises.
public final class AudioRecorder: @unchecked Sendable {

    public enum RecordingError: Error, CustomStringConvertible {
        case permissionDenied
        case noInputDevice
        case cannotConvert(from: Double, to: Double)
        case engineFailed(String)

        public var description: String {
            switch self {
            case .permissionDenied:
                "microphone access has not been granted"
            case .noInputDevice:
                "no audio input device is available"
            case .cannotConvert(let from, let to):
                "cannot resample from \(from) Hz to \(to) Hz"
            case .engineFailed(let detail):
                "the audio engine failed to start: \(detail)"
            }
        }
    }

    /// What WhisperKit expects: 16 kHz, mono, 32-bit float, non-interleaved.
    public static let sampleRate = 16_000.0

    private let engine = AVAudioEngine()
    private let lock = NSLock()
    private var samples: [Float] = []
    private var resampler: AudioResampler?
    private var isRunning = false
    /// Frames the tap could not convert, so a silent failure shows up as a number.
    private var droppedFrames = 0

    public init() {}

    private static var targetFormat: AVAudioFormat? {
        AVAudioFormat(
            commonFormat: .pcmFormatFloat32,
            sampleRate: sampleRate,
            channels: 1,
            interleaved: false
        )
    }

    /// Seconds of audio captured so far, for a level meter or a duration readout.
    public var capturedSeconds: Double {
        lock.lock()
        defer { lock.unlock() }
        return Double(samples.count) / Self.sampleRate
    }

    /// Peak amplitude of the most recent audio, so the interface can show that something is
    /// being heard. A recording indicator that does not move is indistinguishable from a
    /// broken microphone.
    public func recentPeak(overLast seconds: Double = 0.1) -> Float {
        lock.lock()
        defer { lock.unlock() }
        let window = max(1, Int(seconds * Self.sampleRate))
        return samples.suffix(window).reduce(0) { max($0, abs($1)) }
    }

    /// What has been captured so far, from `offset` onwards, while still recording.
    ///
    /// A copy, taken under the lock the tap appends under, so the caller may keep it. For
    /// showing the words while they are being said: the caller remembers how much it has
    /// already dealt with and asks only for the rest.
    public func samples(from offset: Int) -> [Float] {
        lock.lock()
        defer { lock.unlock() }
        guard offset < samples.count else { return [] }
        return Array(samples[max(0, offset)...])
    }

    public func start() throws {
        guard !isRunning else { return }

        let input = engine.inputNode
        let inputFormat = input.inputFormat(forBus: 0)
        guard inputFormat.sampleRate > 0, inputFormat.channelCount > 0 else {
            throw RecordingError.noInputDevice
        }
        guard let resampler = AudioResampler(from: inputFormat) else {
            throw RecordingError.cannotConvert(from: inputFormat.sampleRate, to: Self.sampleRate)
        }
        self.resampler = resampler

        lock.lock()
        samples.removeAll(keepingCapacity: true)
        droppedFrames = 0
        lock.unlock()

        input.installTap(onBus: 0, bufferSize: 4096, format: inputFormat) {
            [weak self] buffer, _ in
            self?.consume(buffer, using: resampler)
        }

        engine.prepare()
        do {
            try engine.start()
        } catch {
            input.removeTap(onBus: 0)
            throw RecordingError.engineFailed(error.localizedDescription)
        }
        isRunning = true
    }

    /// Stops capture and returns everything recorded, leaving the recorder ready to be
    /// started again.
    @discardableResult
    public func stop() -> [Float] {
        guard isRunning else { return [] }
        engine.inputNode.removeTap(onBus: 0)
        engine.stop()
        isRunning = false
        resampler = nil

        lock.lock()
        defer { lock.unlock() }
        let captured = samples
        samples = []
        return captured
    }

    /// Frames the converter refused, which should be zero. Worth surfacing rather than
    /// hiding, because dropped audio is the kind of fault that is otherwise only noticed as
    /// occasional missing words.
    public var dropped: Int { resampler?.droppedFrames ?? droppedFrames }

    // MARK: - Saving

    /// Writes samples to a 16 kHz mono WAV file.
    ///
    /// Not needed for dictation, but needed constantly while working on it: a captured
    /// recording that produced a strange transcript can be listened to, replayed through
    /// `sayingtype transcribe`, and kept as a fixture.
    public static func writeWAV(_ samples: [Float], to url: URL) throws {
        guard
            let format = AVAudioFormat(
                commonFormat: .pcmFormatFloat32,
                sampleRate: sampleRate,
                channels: 1,
                interleaved: false
            )
        else {
            throw RecordingError.cannotConvert(from: sampleRate, to: sampleRate)
        }

        let file = try AVAudioFile(
            forWriting: url,
            settings: [
                AVFormatIDKey: kAudioFormatLinearPCM,
                AVSampleRateKey: sampleRate,
                AVNumberOfChannelsKey: 1,
                AVLinearPCMBitDepthKey: 16,
                AVLinearPCMIsFloatKey: false,
                AVLinearPCMIsBigEndianKey: false,
            ]
        )

        // In chunks, so that a long recording does not need one enormous buffer.
        let chunk = 16_384
        var offset = 0
        while offset < samples.count {
            let count = min(chunk, samples.count - offset)
            guard
                let buffer = AVAudioPCMBuffer(
                    pcmFormat: format,
                    frameCapacity: AVAudioFrameCount(count)
                )
            else { break }
            buffer.frameLength = AVAudioFrameCount(count)
            samples.withUnsafeBufferPointer { source in
                buffer.floatChannelData?[0].update(
                    from: source.baseAddress! + offset,
                    count: count
                )
            }
            try file.write(from: buffer)
            offset += count
        }
    }

    // MARK: - Realtime thread

    /// Called on Core Audio's realtime thread. Keep it short: resample, then append.
    private func consume(_ buffer: AVAudioPCMBuffer, using resampler: AudioResampler) {
        let converted = resampler.resample(buffer)
        guard !converted.isEmpty else {
            lock.lock()
            droppedFrames += Int(buffer.frameLength)
            lock.unlock()
            return
        }
        lock.lock()
        samples.append(contentsOf: converted)
        lock.unlock()
    }
}
