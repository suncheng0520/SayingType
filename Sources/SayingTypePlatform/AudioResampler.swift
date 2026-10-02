import AVFoundation
import Foundation

/// Converts incoming audio buffers to 16 kHz mono float, which is the only format the
/// recognition engine accepts.
///
/// Separated from `AudioRecorder` so that it can be tested. The recorder needs a microphone
/// and a working audio device, which a test machine may not have; this needs neither, and it
/// is where the logic that can quietly be wrong lives. A resampler that drops every second
/// buffer, or duplicates audio because it answered the converter's second request with the
/// same input, produces a transcript that is subtly mangled rather than obviously broken.
public final class AudioResampler: @unchecked Sendable {

    public static let targetSampleRate = 16_000.0

    private let converter: AVAudioConverter
    private let target: AVAudioFormat
    private let inputSampleRate: Double
    private let lock = NSLock()
    private var dropped = 0

    public init?(from inputFormat: AVAudioFormat) {
        guard inputFormat.sampleRate > 0,
            let target = AVAudioFormat(
                commonFormat: .pcmFormatFloat32,
                sampleRate: Self.targetSampleRate,
                channels: 1,
                interleaved: false
            ),
            let converter = AVAudioConverter(from: inputFormat, to: target)
        else { return nil }
        self.converter = converter
        self.target = target
        inputSampleRate = inputFormat.sampleRate
    }

    /// Frames that could not be converted. Should stay at zero.
    public var droppedFrames: Int {
        lock.lock()
        defer { lock.unlock() }
        return dropped
    }

    /// Converts one buffer. Called from Core Audio's realtime thread, so it allocates only
    /// the output buffer and never blocks on anything but its own lock.
    public func resample(_ buffer: AVAudioPCMBuffer) -> [Float] {
        let ratio = Self.targetSampleRate / inputSampleRate
        let capacity = AVAudioFrameCount(Double(buffer.frameLength) * ratio) + 64
        guard capacity > 0,
            let output = AVAudioPCMBuffer(pcmFormat: target, frameCapacity: capacity)
        else {
            recordDrop(buffer.frameLength)
            return []
        }

        // The converter asks for input repeatedly until it has enough. Handing it the same
        // buffer twice would duplicate audio, so the second request reports that no more is
        // available rather than replaying what was already consumed.
        var consumed = false
        var conversionError: NSError?
        converter.convert(to: output, error: &conversionError) { _, status in
            if consumed {
                status.pointee = .noDataNow
                return nil
            }
            consumed = true
            status.pointee = .haveData
            return buffer
        }

        guard conversionError == nil,
            output.frameLength > 0,
            let channel = output.floatChannelData?[0]
        else {
            recordDrop(buffer.frameLength)
            return []
        }
        return Array(UnsafeBufferPointer(start: channel, count: Int(output.frameLength)))
    }

    private func recordDrop(_ frames: AVAudioFrameCount) {
        lock.lock()
        dropped += Int(frames)
        lock.unlock()
    }
}
