import Foundation
import Testing

@testable import Qwen3ASREngine

/// The arithmetic of the audio front end, checked on plain arrays.
///
/// The Fourier transform itself runs on the GPU and is not exercised here; it is checked
/// against the reference implementation in `docs/measurements.md` section 25, and by the
/// model test that runs when a model is installed.
@Suite("Log-mel spectrogram")
struct LogMelSpectrogramTests {

    @Test(
        "a recording gives one frame for every full hundredth of a second",
        arguments: [
            (16_000, 100), (16_159, 100), (16_160, 101), (106_360, 664), (160, 1), (159, 0),
        ])
    func frameCount(samples: Int, frames: Int) {
        #expect(LogMelSpectrogram.frameCount(sampleCount: samples) == frames)
    }

    @Test("the ends are mirrored outward without repeating the end samples")
    func reflectPadding() {
        #expect(LogMelSpectrogram.reflectPadded([1, 2, 3, 4], by: 2) == [3, 2, 1, 2, 3, 4, 3, 2])
        #expect(LogMelSpectrogram.reflectPadded([1, 2, 3, 4, 5], by: 1) == [2, 1, 2, 3, 4, 5, 4])
    }

    @Test("mirroring adds exactly half a window at each end")
    func reflectPaddingLength() {
        let samples = (0..<1000).map(Float.init)
        let padded = LogMelSpectrogram.reflectPadded(samples, by: 200)
        #expect(padded.count == 1400)
        #expect(Array(padded[200..<1200]) == samples)
        #expect(padded[0] == 200)
        #expect(padded[199] == 1)
        #expect(padded[1200] == 998)
        #expect(padded[1399] == 799)
    }

    @Test("the taper starts at zero, peaks in the middle, and is the periodic kind")
    func hannWindow() {
        let window = LogMelSpectrogram.hannWindow(400)
        #expect(window.count == 400)
        #expect(window[0] == 0)
        #expect(window[200] == 1)
        #expect(abs(window[100] - 0.5) < 1e-6)
        // Reference values. A symmetric window would end on zero; this one does not.
        #expect(abs(window[1] - 6.168376e-05) < 1e-9)
        #expect(abs(window[399] - 6.168376e-05) < 1e-9)
    }

    @Test("the filter bank has one row for each frequency and one column for each band")
    func filterShape() {
        let filters = LogMelSpectrogram.melFilters(bandCount: 128)
        #expect(filters.count == 201)
        #expect(filters.allSatisfy { $0.count == 128 })
        #expect(filters.allSatisfy { $0.allSatisfy { $0 >= 0 } })
    }

    /// Values from the reference implementation's filter bank for the same settings.
    @Test(
        "the filter bank matches the reference at points across the range",
        arguments: [
            (1, 0, 0.0123739863), (6, 10, 0.0112891844), (25, 41, 0.0102026378),
            (25, 42, 0.0316114589), (43, 64, 0.0180915176), (102, 100, 0.00940941625),
            (195, 127, 0.00504160168), (199, 127, 0.0011142802),
            (0, 0, 0), (26, 42, 0), (200, 127, 0), (2, 1, 0),
        ])
    func filterValues(frequency: Int, band: Int, expected: Double) {
        let filters = LogMelSpectrogram.melFilters(bandCount: 128)
        #expect(abs(Double(filters[frequency][band]) - expected) < 1e-8)
    }

    @Test("the filter bank as a whole matches the reference")
    func filterTotals() {
        let filters = LogMelSpectrogram.melFilters(bandCount: 128)
        let total = filters.reduce(0.0) { $0 + $1.reduce(0.0) { $0 + Double($1) } }
        let largest = filters.map { $0.max() ?? 0 }.max() ?? 0
        #expect(abs(total - 3.1909855285) < 1e-5)
        #expect(abs(Double(largest) - 0.0416817493) < 1e-8)
    }

    @Test("a pure tone at 1 kHz lands in the band the reference puts it in")
    func bandOfOneKilohertz() {
        let filters = LogMelSpectrogram.melFilters(bandCount: 128)
        // Bin 25 of 201 is 1 kHz at this sample rate.
        let row = filters[25]
        #expect(row.firstIndex(of: row.max() ?? 0) == 42)
    }
}
