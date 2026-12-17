import AVFoundation
import Foundation

/// Reads a sound file as the 16 kHz mono samples the model takes.
///
/// Here, and not shared with the app's recorder, because the engine targets do not depend
/// on the platform layer and this is a dozen lines. The whole file is read at once, which
/// suits recordings of the length people dictate.
enum AudioFile {

    enum ReadError: Error, CustomStringConvertible {
        case unreadable(String)

        var description: String {
            switch self {
            case .unreadable(let detail): "could not read the audio: \(detail)"
            }
        }
    }

    static let sampleRate = 16_000.0

    static func samples(at url: URL) throws -> [Float] {
        let file: AVAudioFile
        do {
            file = try AVAudioFile(forReading: url)
        } catch {
            throw ReadError.unreadable("\(url.lastPathComponent): \(error.localizedDescription)")
        }
        let source = file.processingFormat
        let frames = AVAudioFrameCount(file.length)
        guard frames > 0 else { return [] }
        guard
            let target = AVAudioFormat(
                commonFormat: .pcmFormatFloat32, sampleRate: sampleRate, channels: 1,
                interleaved: false),
            let converter = AVAudioConverter(from: source, to: target),
            let input = AVAudioPCMBuffer(pcmFormat: source, frameCapacity: frames)
        else {
            throw ReadError.unreadable("\(url.lastPathComponent) is in a format with no converter")
        }
        do {
            try file.read(into: input)
        } catch {
            throw ReadError.unreadable("\(url.lastPathComponent): \(error.localizedDescription)")
        }

        let capacity = AVAudioFrameCount(Double(frames) * sampleRate / source.sampleRate) + 1024
        guard let output = AVAudioPCMBuffer(pcmFormat: target, frameCapacity: capacity) else {
            throw ReadError.unreadable("\(url.lastPathComponent) is too long to hold in memory")
        }
        // The converter asks for input until it has enough. It is given the file once and
        // then told there is no more, which also makes it flush what it was holding back.
        var supplied = false
        var failure: NSError?
        converter.convert(to: output, error: &failure) { _, status in
            if supplied {
                status.pointee = .endOfStream
                return nil
            }
            supplied = true
            status.pointee = .haveData
            return input
        }
        if let failure {
            throw ReadError.unreadable("\(url.lastPathComponent): \(failure.localizedDescription)")
        }
        guard let channel = output.floatChannelData?[0] else { return [] }
        return Array(UnsafeBufferPointer(start: channel, count: Int(output.frameLength)))
    }
}
