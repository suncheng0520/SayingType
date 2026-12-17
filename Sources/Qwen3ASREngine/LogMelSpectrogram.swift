import Foundation
import MLX

/// Turns 16 kHz samples into the picture of sound the model's encoder reads: one column of
/// 128 loudness values, low pitch to high, for every hundredth of a second.
///
/// This is Whisper's front end, which Qwen3-ASR reuses unchanged, so the numbers here are
/// not choices. The audio is mirrored for a fortieth of a second at each end so that the
/// first and last frames are centred on real samples. A 25 ms window slides along in 10 ms
/// steps; each position is tapered, Fourier-transformed and squared to give the energy at
/// 201 frequencies; those are pooled into 128 bands spaced the way hearing is, narrow at
/// the bottom and wide at the top. Then the logarithm, a floor 8 units under the loudest
/// point so that digital silence is not a cliff, and a shift into roughly -1...1.
///
/// The parts that are arithmetic on plain arrays are static and tested without a GPU. The
/// transform itself runs in MLX.
struct LogMelSpectrogram {

    static let sampleRate = 16_000
    /// Samples under the window: 25 ms.
    static let frameLength = 400
    /// Samples between one frame and the next: 10 ms.
    static let hop = 160

    let bandCount: Int
    private let filters: MLXArray
    private let window: MLXArray

    init(bandCount: Int) {
        self.bandCount = bandCount
        let bank = Self.melFilters(bandCount: bandCount)
        filters = MLXArray(bank.flatMap { $0 }, [bank.count, bandCount])
        window = MLXArray(Self.hannWindow(Self.frameLength))
    }

    /// The features for a recording, as `[bands, frames]`.
    ///
    /// The recording must be longer than half a window, which the engine guarantees by
    /// lengthening anything short before it gets here.
    func callAsFunction(_ samples: [Float]) -> MLXArray {
        let frames = Self.frameCount(sampleCount: samples.count)
        precondition(frames > 0 && samples.count > Self.frameLength / 2)
        let padded = MLXArray(Self.reflectPadded(samples, by: Self.frameLength / 2))
        // Every frame is a view onto the same samples, 160 further along than the last.
        let framed = asStrided(padded, [frames, Self.frameLength], strides: [Self.hop, 1])
        let spectrum = MLXFFT.rfft(framed * window, axis: -1)
        let power = abs(spectrum).square()
        let bands = log10(maximum(matmul(power, filters), MLXArray(Float(1e-10))))
        let floored = maximum(bands, bands.max() - 8)
        return ((floored + 4) / 4).transposed(1, 0)
    }

    // MARK: - Arithmetic

    /// How many frames a recording gives: one per full hop.
    ///
    /// The transform itself produces one more, centred on the very end of the audio, and
    /// Whisper's front end has always thrown that one away.
    static func frameCount(sampleCount: Int) -> Int { sampleCount / hop }

    /// The samples with their first and last `count` mirrored outward, not repeating the
    /// end samples themselves: `[a b c d]` by 2 is `[c b a b c d c b]`.
    static func reflectPadded(_ samples: [Float], by count: Int) -> [Float] {
        precondition(samples.count > count)
        var padded: [Float] = []
        padded.reserveCapacity(samples.count + 2 * count)
        padded.append(contentsOf: samples[1...count].reversed())
        padded.append(contentsOf: samples)
        padded.append(
            contentsOf: samples[(samples.count - count - 1)..<(samples.count - 1)].reversed())
        return padded
    }

    /// The taper applied to each frame: a raised cosine that starts at zero and would
    /// reach zero again one sample past the end.
    static func hannWindow(_ length: Int) -> [Float] {
        (0..<length).map { Float(0.5 - 0.5 * cos(2 * Double.pi * Double($0) / Double(length))) }
    }

    /// The weights that pool 201 frequencies into bands, as `[frequency][band]`.
    ///
    /// Each band is a triangle: zero at the centre of the band below, one at its own centre,
    /// zero at the centre of the band above. The centres are evenly spaced on the mel scale,
    /// which is linear in pitch up to 1 kHz and logarithmic above. Each triangle is then
    /// divided by its width, so that a wide band at the top does not read as louder than a
    /// narrow one at the bottom merely for covering more frequencies.
    static func melFilters(
        bandCount: Int,
        frequencyCount: Int = frameLength / 2 + 1,
        topFrequency: Double = Double(sampleRate) / 2
    ) -> [[Float]] {
        func mel(_ hertz: Double) -> Double {
            hertz < 1000 ? 3 * hertz / 200 : 15 + log(hertz / 1000) * (27 / log(6.4))
        }
        func hertz(_ mel: Double) -> Double {
            mel < 15 ? 200 * mel / 3 : 1000 * exp((mel - 15) * (log(6.4) / 27))
        }
        let top = mel(topFrequency)
        let centres = (0..<(bandCount + 2)).map {
            hertz(top * Double($0) / Double(bandCount + 1))
        }
        return (0..<frequencyCount).map { bin in
            let frequency = topFrequency * Double(bin) / Double(frequencyCount - 1)
            return (0..<bandCount).map { band in
                let rising = (frequency - centres[band]) / (centres[band + 1] - centres[band])
                let falling =
                    (centres[band + 2] - frequency) / (centres[band + 2] - centres[band + 1])
                let width = centres[band + 2] - centres[band]
                return Float(max(0, min(rising, falling)) * 2 / width)
            }
        }
    }
}
