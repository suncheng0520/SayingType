import Foundation
import Testing

@testable import Qwen3ASREngine

@Suite("Reading a sound file for the model")
struct AudioFileTests {

    @Test("a file already at 16 kHz mono comes back sample for sample")
    func nativeFormat() throws {
        let folder = try Self.folder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let tone = Self.tone(hertz: 440, seconds: 0.5, sampleRate: 16_000)
        let url = folder.appendingPathComponent("tone.wav")
        try Self.wave(channels: [tone], sampleRate: 16_000).write(to: url)

        let samples = try AudioFile.samples(at: url)
        #expect(samples.count == tone.count)
        // Sixteen-bit storage rounds each sample to one part in 32,768.
        let worst = zip(samples, tone).map { abs($0 - $1) }.max() ?? 1
        #expect(worst < 1e-4)
    }

    @Test("a 48 kHz stereo file becomes 16 kHz mono of the same length in time")
    func resampledAndMixed() throws {
        let folder = try Self.folder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let tone = Self.tone(hertz: 440, seconds: 1.0, sampleRate: 48_000)
        let url = folder.appendingPathComponent("stereo.wav")
        try Self.wave(channels: [tone, tone], sampleRate: 48_000).write(to: url)

        let samples = try AudioFile.samples(at: url)
        // A second of sound, give or take what the converter's filter holds at the edges.
        #expect(abs(samples.count - 16_000) < 200)
        // Still the same tone and about as loud: 440 Hz crosses zero 880 times a second.
        let middle = Array(samples[2_000..<14_000])
        let crossings = zip(middle, middle.dropFirst()).filter { ($0 < 0) != ($1 < 0) }.count
        #expect(abs(crossings - 660) <= 2)
        let peak = middle.map { abs($0) }.max() ?? 0
        #expect(peak > 0.4 && peak < 0.6)
    }

    @Test("a file with a header and no sound is empty rather than an error")
    func emptyFile() throws {
        let folder = try Self.folder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let url = folder.appendingPathComponent("empty.wav")
        try Self.wave(channels: [[]], sampleRate: 16_000).write(to: url)
        #expect(try AudioFile.samples(at: url).isEmpty)
    }

    @Test("a file that is not there is reported by name")
    func missingFile() {
        let url = URL(fileURLWithPath: "/nonexistent/sayingtype-no-such-recording.wav")
        #expect {
            try AudioFile.samples(at: url)
        } throws: { error in
            "\(error)".contains("sayingtype-no-such-recording.wav")
        }
    }

    @Test("a file that is not sound is refused")
    func notAudio() throws {
        let folder = try Self.folder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let url = folder.appendingPathComponent("notes.wav")
        try Data("this is text, not a recording".utf8).write(to: url)
        #expect(throws: AudioFile.ReadError.self) {
            try AudioFile.samples(at: url)
        }
    }

    // MARK: - Making files

    private static func folder() throws -> URL {
        let folder = FileManager.default.temporaryDirectory
            .appendingPathComponent("sayingtype-audio-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        return folder
    }

    private static func tone(hertz: Double, seconds: Double, sampleRate: Double) -> [Float] {
        (0..<Int(seconds * sampleRate)).map {
            Float(0.5 * sin(2 * Double.pi * hertz * Double($0) / sampleRate))
        }
    }

    /// A sixteen-bit PCM WAVE file, written out by hand so that the test does not read a
    /// file with the same code that wrote it.
    private static func wave(channels: [[Float]], sampleRate: Int) -> Data {
        let frames = channels.map(\.count).min() ?? 0
        let width = channels.count * 2
        var data = Data()
        func append<T: FixedWidthInteger>(_ value: T) {
            withUnsafeBytes(of: value.littleEndian) { data.append(contentsOf: $0) }
        }
        data.append(contentsOf: Array("RIFF".utf8))
        append(UInt32(36 + frames * width))
        data.append(contentsOf: Array("WAVEfmt ".utf8))
        append(UInt32(16))
        append(UInt16(1))  // PCM
        append(UInt16(channels.count))
        append(UInt32(sampleRate))
        append(UInt32(sampleRate * width))
        append(UInt16(width))
        append(UInt16(16))
        data.append(contentsOf: Array("data".utf8))
        append(UInt32(frames * width))
        for frame in 0..<frames {
            for channel in channels {
                append(Int16((channel[frame] * 32_767).rounded()))
            }
        }
        return data
    }
}
