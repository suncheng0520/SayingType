import AVFoundation
import Foundation
import SayingTypeAudio
import Testing

@testable import SayingTypePlatform

/// Builds a buffer of a sine wave, so the resampler can be tested without a microphone.
///
/// The machine that runs these tests may have no audio device at all, and on this one
/// Core Audio refuses to start from a non-interactive process. None of that matters here:
/// the risky logic is the sample-rate conversion, and a synthetic buffer exercises it
/// exactly as a real one would.
private func sineBuffer(
    sampleRate: Double,
    seconds: Double,
    frequency: Double = 440,
    amplitude: Float = 0.5
) -> AVAudioPCMBuffer {
    let format = AVAudioFormat(
        commonFormat: .pcmFormatFloat32,
        sampleRate: sampleRate,
        channels: 1,
        interleaved: false
    )!
    let frames = AVAudioFrameCount(sampleRate * seconds)
    let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: frames)!
    buffer.frameLength = frames
    let channel = buffer.floatChannelData![0]
    for index in 0..<Int(frames) {
        let phase = 2 * Double.pi * frequency * Double(index) / sampleRate
        channel[index] = amplitude * Float(sin(phase))
    }
    return buffer
}

private func format(_ sampleRate: Double) -> AVAudioFormat {
    AVAudioFormat(
        commonFormat: .pcmFormatFloat32,
        sampleRate: sampleRate,
        channels: 1,
        interleaved: false
    )!
}

@Suite("Audio resampling")
struct AudioResamplerTests {

    @Test("48 kHz input becomes 16 kHz output at a third of the length")
    func downsamplesFromDeviceRate() throws {
        // 48 kHz mono is what this machine's input device actually reports.
        let resampler = try #require(AudioResampler(from: format(48_000)))
        let output = resampler.resample(sineBuffer(sampleRate: 48_000, seconds: 1))
        #expect(abs(output.count - 16_000) < 200, "got \(output.count) samples, wanted ~16000")
        #expect(resampler.droppedFrames == 0)
    }

    @Test("44.1 kHz input also converts")
    func downsamplesFromCDRate() throws {
        let resampler = try #require(AudioResampler(from: format(44_100)))
        let output = resampler.resample(sineBuffer(sampleRate: 44_100, seconds: 1))
        #expect(abs(output.count - 16_000) < 300, "got \(output.count) samples")
    }

    @Test("16 kHz input passes through at the same length")
    func passthrough() throws {
        let resampler = try #require(AudioResampler(from: format(16_000)))
        let output = resampler.resample(sineBuffer(sampleRate: 16_000, seconds: 1))
        #expect(abs(output.count - 16_000) < 100)
    }

    @Test("amplitude survives conversion")
    func amplitudeIsPreserved() throws {
        let resampler = try #require(AudioResampler(from: format(48_000)))
        let output = resampler.resample(
            sineBuffer(sampleRate: 48_000, seconds: 0.5, frequency: 200, amplitude: 0.5)
        )
        let peak = output.reduce(0) { max($0, abs($1)) }
        #expect(peak > 0.4 && peak < 0.6, "peak was \(peak), expected about 0.5")
    }

    @Test("successive buffers accumulate rather than overwrite")
    func successiveBuffersAccumulate() throws {
        // The failure this guards against is the converter's second request for input being
        // answered with the same buffer, which duplicates audio, or with nothing, which
        // loses it. Ten tenths of a second must come to one second.
        let resampler = try #require(AudioResampler(from: format(48_000)))
        var total = 0
        for _ in 0..<10 {
            total += resampler.resample(sineBuffer(sampleRate: 48_000, seconds: 0.1)).count
        }
        #expect(abs(total - 16_000) < 400, "ten 0.1s buffers gave \(total) samples")
        #expect(resampler.droppedFrames == 0)
    }

    @Test("a silent buffer converts to silence, not to nothing")
    func silenceIsStillAudio() throws {
        let resampler = try #require(AudioResampler(from: format(48_000)))
        let output = resampler.resample(
            sineBuffer(sampleRate: 48_000, seconds: 0.5, amplitude: 0)
        )
        #expect(!output.isEmpty, "silence must still produce samples")
        #expect(output.allSatisfy { $0 == 0 })
    }

    @Test("an empty buffer is handled without dropping anything")
    func emptyBuffer() throws {
        let resampler = try #require(AudioResampler(from: format(48_000)))
        let output = resampler.resample(sineBuffer(sampleRate: 48_000, seconds: 0))
        #expect(output.isEmpty)
    }

    @Test("a nonsense input format is refused at construction")
    func refusesBadFormat() {
        #expect(AudioResampler(from: format(0)) == nil)
    }
}

@Suite("Permissions")
struct PermissionsTests {

    @Test("every permission explains itself and links somewhere")
    func metadataIsComplete() {
        for permission in Permission.allCases {
            #expect(!permission.title.isEmpty)
            #expect(!permission.consequence.isEmpty, "\(permission) has no stated consequence")
            #expect(permission.settingsURL != nil, "\(permission) has no settings link")
        }
    }

    @Test("the report names every permission")
    func reportIsComplete() {
        let report = Permissions.report()
        for permission in Permission.allCases {
            #expect(report.contains(permission.title), "\(permission.title) missing from report")
        }
    }

    @Test("state is readable without crashing, whatever it is")
    func stateIsReadable() {
        for permission in Permission.allCases {
            _ = Permissions.state(of: permission)
        }
    }
}
