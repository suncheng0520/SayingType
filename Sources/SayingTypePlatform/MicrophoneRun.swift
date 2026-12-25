import AVFoundation
import Foundation
import SayingTypeAudio

/// One stretch of listening on one input device.
///
/// `AudioRecorder` is written against this and not against `AVAudioEngine`, so that what it
/// does when a device goes away can be tested on a machine with no microphone at all.
protocol CaptureRun {
    /// What the device delivers, for the log: "48000 Hz, 1 ch".
    var format: String { get }
    /// Frames that could not be converted. Should stay at zero.
    var dropped: Int { get }
    /// Stops listening. Called once.
    func stop()
}

/// The microphone, on whatever the system's input device is at the moment this is made.
///
/// One of these is one `AVAudioEngine`, used once, so that nothing about an earlier device
/// is remembered. On a Studio Display's microphone a new engine starts in 0.63 s where a
/// kept one took 0.55 s.
///
/// It does not tell the engine what format to deliver. It used to: it read the device's
/// format, asked for exactly that, and started. With Bluetooth headphones as the input,
/// starting is itself what changes the format, because the headphones leave their music
/// mode at 48 kHz for their call mode at 24 kHz. The engine then refused to start at all:
/// "formats don't match, input hardware format 24000 Hz, tap format 48000 Hz", error
/// -10868. So the format is whatever arrives, and each buffer says what it is.
final class MicrophoneRun: CaptureRun, @unchecked Sendable {

    /// Converts what arrives, whatever rate it arrives at.
    ///
    /// Used from Core Audio's realtime thread only, apart from the count of dropped frames.
    /// A converter for the format the device had when the engine was made is ready in
    /// advance; a buffer in any other format gets a new one, once.
    private final class Converting: @unchecked Sendable {
        private var resampler: AudioResampler
        private var format: AVAudioFormat
        private let lock = NSLock()
        private var droppedBefore = 0
        private var unconvertible = 0

        init(_ resampler: AudioResampler, from format: AVAudioFormat) {
            self.resampler = resampler
            self.format = format
        }

        func resample(_ buffer: AVAudioPCMBuffer) -> [Float] {
            if buffer.format != format {
                guard let replacement = AudioResampler(from: buffer.format) else {
                    lock.lock()
                    unconvertible += Int(buffer.frameLength)
                    lock.unlock()
                    return []
                }
                lock.lock()
                droppedBefore += resampler.droppedFrames
                resampler = replacement
                format = buffer.format
                lock.unlock()
            }
            return resampler.resample(buffer)
        }

        var dropped: Int {
            lock.lock()
            defer { lock.unlock() }
            return droppedBefore + unconvertible + resampler.droppedFrames
        }
    }

    private let engine: AVAudioEngine
    private let converting: Converting
    private var observer: NSObjectProtocol?
    let format: String

    /// - Parameters:
    ///   - deliver: Called on Core Audio's realtime thread with 16 kHz mono samples. It
    ///     must be short and must not block.
    ///   - changed: Called when the system has stopped this engine because its device
    ///     changed. It runs on the engine's own queue, where the engine must not be
    ///     stopped or released, so it must only pass the news on.
    init(
        deliver: @escaping @Sendable ([Float]) -> Void,
        changed: @escaping @Sendable () -> Void
    ) throws {
        let engine = AVAudioEngine()
        let input = engine.inputNode
        let inputFormat = input.inputFormat(forBus: 0)
        guard inputFormat.sampleRate > 0, inputFormat.channelCount > 0 else {
            throw AudioRecorder.RecordingError.noInputDevice
        }
        guard let resampler = AudioResampler(from: inputFormat) else {
            throw AudioRecorder.RecordingError.cannotConvert(
                from: inputFormat.sampleRate, to: AudioRecorder.sampleRate)
        }

        let converting = Converting(resampler, from: inputFormat)
        input.installTap(onBus: 0, bufferSize: 4096, format: nil) { buffer, _ in
            let converted = converting.resample(buffer)
            if !converted.isEmpty { deliver(converted) }
        }
        engine.prepare()
        do {
            try engine.start()
        } catch {
            input.removeTap(onBus: 0)
            throw AudioRecorder.RecordingError.engineFailed(error.localizedDescription)
        }

        self.engine = engine
        self.converting = converting
        format = "\(Int(inputFormat.sampleRate)) Hz, \(inputFormat.channelCount) ch"
        observer = NotificationCenter.default.addObserver(
            forName: .AVAudioEngineConfigurationChange, object: engine, queue: nil
        ) { _ in
            changed()
        }
    }

    var dropped: Int { converting.dropped }

    func stop() {
        if let observer {
            NotificationCenter.default.removeObserver(observer)
        }
        observer = nil
        engine.inputNode.removeTap(onBus: 0)
        engine.stop()
    }
}
