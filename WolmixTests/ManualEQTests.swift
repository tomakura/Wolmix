import Foundation
import Testing
@testable import Wolmix

@Suite @MainActor
struct ManualEQTests {
    private func render(_ eq: ManualEQProcessor, rate: Double = 48000, hz: Double = 1000) -> [Float] {
        var samples = (0..<8192).flatMap { i -> [Float] in
            let x = Float(sin(2 * .pi * hz * Double(i) / rate))
            return [x, 0]
        }
        samples.withUnsafeMutableBufferPointer { p in
            eq.process(input: p.baseAddress!, output: p.baseAddress!, frameCount: p.count / 2)
        }
        return samples
    }

    @Test func dialMapping() {
        let hz = EQDialScale(limits: 20...20000)
        let gain = EQDialScale(limits: -24...24)
        let trim = EQDialScale(limits: -60...24)
        #expect(trim.fraction(0) == 0.5)
        #expect(trim.value(0.25) == -30)
        #expect(trim.value(0.75) == 12)
        for db in [-60.0, -5, 0, 1.5, 24] {
            #expect(abs(trim.value(trim.fraction(db)) - db) < 0.001)
        }
        let q = EQDialScale(limits: 0.1...20)
        #expect(abs(hz.value(1.0 / 3) - 200) < 0.001)
        #expect(gain.value(0.5) == 0)
        #expect(gain.arc(-12) == 0.1875...0.375)
        #expect(gain.arc(0) == 0.375...0.375)
        #expect(gain.arc(12) == 0.375...0.5625)
        #expect(hz.arc(20) == 0...0)
        #expect(gain.value(-1) == -24)
        #expect(gain.value(2) == 24)
        #expect(abs(q.value(q.fraction(1.4)) - 1.4) < 0.00001)
    }

    @Test func plotMatchesAudioAndPointerCoordinates() {
        let size = CGSize(width: 540, height: 200)
        var profile = AutoEQProfile.manualDefault
        let band = AutoEQFilter(type: .peaking, frequency: 1000, gainDB: 6, q: 1)
        profile.filters = [band]
        profile.preampDB = -2
        for rate in [44100.0, 48000, 96000] {
            let plot = EQPlot(profile: profile, rate: rate)
            let processor = ManualEQProcessor(sampleRate: rate)
            processor.updateProfile(profile)
            let peak = render(processor, rate: rate).suffix(4096).max()!
            #expect(abs(plot.response(1000) - 20 * log10(Double(peak))) < 0.02)
            let restored = plot.moved(band, to: plot.point(band, size), size: size)
            #expect(abs(restored.frequency - 1000) < 0.001)
            #expect(restored.gainDB == 6)
            let edge = plot.moved(band, to: CGPoint(x: -10, y: 400), size: size)
            #expect(edge.frequency == 20 && edge.gainDB == -24)
        }
        profile.filters[0].disabled = true
        #expect(EQPlot(profile: profile, rate: 48000).response(1000) == -2)
    }

    @Test func centerAndIsolation() {
        let eq = ManualEQProcessor(sampleRate: 48000)
        var profile = AutoEQProfile.manualDefault
        profile.filters = Array(repeating: .init(type: .peaking, frequency: 1000, gainDB: 1, q: 2), count: 13)
        profile.filters[0].disabled = true
        profile.preampDB = -6
        eq.updateProfile(profile)
        for rate in [44100.0, 48000, 96000] {
            eq.updateSampleRate(rate)
            let samples = render(eq, rate: rate)
            #expect(samples.allSatisfy { $0.isFinite })
            #expect(stride(from: 1, to: samples.count, by: 2).allSatisfy { samples[$0] == 0 })
            #expect(abs(samples.suffix(4096).max()! - 1.99526) < 0.002)
        }
        eq.updateProfile(nil)
        #expect(render(eq).max() == 1)
    }

    @Test func filtersAndLimits() {
        let eq = ManualEQProcessor(sampleRate: 48000)
        var profile = AutoEQProfile.manualDefault
        for type in AutoEQFilter.FilterType.allCases {
            profile.filters = [.init(type: type, frequency: 1000, gainDB: 6, q: 0.707)]
            eq.updateProfile(profile)
            let peak = render(eq).suffix(4096).max()!
            switch type {
            case .peaking: #expect(abs(peak - 1.995) < 0.002)
            case .lowShelf, .highShelf: #expect(abs(peak - 1.413) < 0.002)
            case .notch: #expect(peak < 0.001)
            case .highPass, .lowPass:
                #expect(abs(peak - 0.707) < 0.002)
                let bass = render(eq, hz: 100).suffix(4096).max()!
                #expect(type == .lowPass ? bass > 0.99 : bass < 0.02)
            }
        }
        profile.filters = [.init(type: .peaking, frequency: 30000, gainDB: 40, q: 0)]
        let band = profile.manualBands(sampleRate: 32000)[0]
        #expect(band.frequency == 15999 && band.q == 0.1 && band.gainDB == 24)
    }

    @Test func fftAndPreamp() {
        let eq = ManualEQProcessor(sampleRate: 48000)
        var profile = AutoEQProfile.manualDefault
        profile.preampDB = 6
        eq.updateProfile(profile)
        for before in [true, false] {
            eq.analyzer.start(before: before)
            _ = render(eq, hz: 1500)
            let peaks = eq.analyzer.takeLevels()
            #expect(abs(peaks.x - 1) < 0.001)
            #expect(abs(peaks.y - 1.99526) < 0.001)
            #expect(eq.analyzer.takeLevels() == .zero)
            _ = render(eq, hz: 3000)
            let bins = eq.analyzer.spectrum()!
            #expect(bins.max() == bins[128])
            #expect(abs(bins[128] - (before ? -6.0206 : -0.0206)) < 0.01)
            #expect(eq.analyzer.takeClip())
            #expect(!eq.analyzer.takeClip())
        }
        eq.analyzer.stop()
        _ = render(eq)
        #expect(eq.analyzer.spectrum() == nil)
    }

    @Test func simultaneousPrePostSpectrumShowsEQDifference() {
        let eq = ManualEQProcessor(sampleRate: 48000)
        var profile = AutoEQProfile.manualDefault
        profile.filters = [.init(type: .peaking, frequency: 1500, gainDB: 6, q: 1.5)]
        eq.updateProfile(profile)
        eq.analyzer.start()
        _ = render(eq, hz: 1500)
        let pair = eq.analyzer.spectrumPair()!
        let bin = 128 // 1500 Hz at 48000 / 4096
        let diff = pair.post[bin] - pair.pre[bin]
        #expect(abs(diff - 6.0) < 0.2)
    }

    @Test func autoHeadroomPreventsClippingAndSpeakerProtectionCutsSubBass() {
        let eq = ManualEQProcessor(sampleRate: 48000)
        var profile = AutoEQProfile.manualDefault
        profile.filters = [.init(type: .peaking, frequency: 1000, gainDB: 12, q: 1)]
        let compensation = ManualEQProcessor.autoHeadroomDB(for: profile, sampleRate: 48000)
        #expect(compensation < -11.8 && compensation > -12.2)

        eq.updateProfile(profile, protection: .init(autoHeadroom: true, speakerProtection: false))
        let peak = render(eq, hz: 1000).suffix(4096).max()!
        #expect(peak <= 1.0 && peak > 0.85)

        // Mac built-in speaker protection adds 75 Hz Butterworth HPF -> strong attenuation at 35 Hz
        var flat = AutoEQProfile.manualDefault
        flat.filters = []
        eq.updateProfile(flat, protection: .init(autoHeadroom: true, speakerProtection: true))
        let subBass = render(eq, hz: 35).suffix(4096).max()!
        let mid = render(eq, hz: 1000).suffix(4096).max()!
        #expect(subBass < 0.30)
        #expect(mid > 0.90)
    }

    @Test func smartDoubleClickChoosesFilterShapeByLocation() {
        let plot = EQPlot(profile: .manualDefault, rate: 48000)
        let size = CGSize(width: 600, height: 240)
        func pt(hz: Double, db: Double) -> CGPoint {
            let x = size.width * log(hz / 20) / log(plot.upper / 20)
            let y = size.height * (0.5 - db / 48)
            return CGPoint(x: x, y: y)
        }
        #expect(plot.suggestedBand(at: pt(hz: 35, db: 0), size: size).type == .highPass)
        #expect(plot.suggestedBand(at: pt(hz: 15000, db: 0), size: size).type == .lowPass)
        #expect(plot.suggestedBand(at: pt(hz: 100, db: 6), size: size).type == .lowShelf)
        #expect(plot.suggestedBand(at: pt(hz: 8000, db: -5), size: size).type == .highShelf)
        #expect(plot.suggestedBand(at: pt(hz: 1000, db: 4), size: size).type == .peaking)
    }
}
