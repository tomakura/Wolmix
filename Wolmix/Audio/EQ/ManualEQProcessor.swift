import Foundation
import Synchronization

extension AutoEQProfile {
    func manualBands(sampleRate: Double) -> [AutoEQFilter] {
        filters.compactMap { band in
            guard band.disabled != true else { return nil }
            var result = band
            result.frequency = min(max(20, band.frequency), min(20_000, sampleRate / 2 - 1))
            result.gainDB = min(24, max(-24, band.gainDB))
            result.q = min(20, max(0.1, band.q))
            return result
        }
    }
}

/// One HAL reader per output branch. Only the control thread builds and releases cascades.
final class ManualEQProcessor: @unchecked Sendable, BiquadProcessable {
    private struct Section {
        let b0, b1, b2, a1, a2: Double
        var z1 = SIMD2<Double>.zero
        var z2 = SIMD2<Double>.zero

        mutating func tick(_ x: SIMD2<Double>) -> SIMD2<Double> {
            let y = x * b0 + z1
            z1 = x * b1 - y * a1 + z2
            z2 = x * b2 - y * a2
            return y
        }
    }

    private final class Cascade {
        let gain: Double
        let sections: UnsafeMutableBufferPointer<Section>
        let rate: Double

        init(_ profile: AutoEQProfile, rate: Double) {
            self.rate = rate
            gain = pow(10, Double(min(24, max(-24, profile.preampDB))) / 20)
            let bands = profile.manualBands(sampleRate: rate)
            let c = BiquadMath.coefficientsForAutoEQFilters(
                bands, sampleRate: rate, profileOptimizedRate: rate
            )
            sections = .allocate(capacity: bands.count)
            for i in sections.indices {
                let j = i * 5
                sections.initializeElement(at: i, to: Section(
                    b0: c[j], b1: c[j+1], b2: c[j+2], a1: c[j+3], a2: c[j+4]
                ))
            }
        }

        deinit {
            sections.deinitialize()
            sections.deallocate()
        }
    }

    private let published = Atomic<UnsafeMutableRawPointer?>(nil)
    private let reading = Atomic(false)
    private let load = Atomic<Int>(0)
    private var retired: [Cascade] = []
    private var current: Cascade?
    private var profile: AutoEQProfile?
    private(set) var sampleRate: Double
    let analyzer = ManualEQAnalyzer()
    var isEnabled: Bool { published.load(ordering: .acquiring) != nil }
    var loadPercent: Int { load.load(ordering: .relaxed) }

    init(sampleRate: Double) {
        self.sampleRate = sampleRate
    }

    func updateSampleRate(_ rate: Double) {
        guard sampleRate != rate else { return }
        sampleRate = rate
        rebuild()
    }

    func updateProfile(_ profile: AutoEQProfile?) {
        guard self.profile != profile else { return }
        self.profile = profile
        rebuild()
    }

    private func rebuild() {
        dispatchPrecondition(condition: .onQueue(.main))
        if let current { retired.append(current) }
        current = profile.map { Cascade($0, rate: sampleRate) }
        published.store(current.map { Unmanaged.passUnretained($0).toOpaque() }, ordering: .sequentiallyConsistent)
        // The reader sets its flag before fetching the pointer. Once idle, no future
        // reader can acquire a retired cascade. Never destroy one on the HAL thread.
        if !reading.load(ordering: .sequentiallyConsistent) { retired.removeAll() }
    }

    func process(input: UnsafePointer<Float>, output: UnsafeMutablePointer<Float>, frameCount: Int) {
        guard frameCount > 0 else { return }
        reading.store(true, ordering: .sequentiallyConsistent)
        defer { reading.store(false, ordering: .sequentiallyConsistent) }
        let tap = analyzer.tap.load(ordering: .acquiring)
        if tap != 0 { analyzer.recordInput(input, count: frameCount) }
        if tap > 0 { analyzer.capture(input, count: frameCount, source: tap) }
        if let pointer = published.load(ordering: .sequentiallyConsistent) {
            let start = clock_gettime_nsec_np(CLOCK_UPTIME_RAW)
            let cascade = Unmanaged<Cascade>.fromOpaque(pointer).takeUnretainedValue()
            for i in stride(from: 0, to: frameCount * 2, by: 2) {
                var x = SIMD2(Double(input[i]), Double(input[i+1])) * cascade.gain
                for j in cascade.sections.indices { x = cascade.sections[j].tick(x) }
                output[i] = Float(x.x)
                output[i+1] = Float(x.y)
            }
            let elapsed = clock_gettime_nsec_np(CLOCK_UPTIME_RAW) - start
            load.store(Int(Double(elapsed) * cascade.rate / Double(frameCount) / 1e7), ordering: .relaxed)
            withExtendedLifetime(cascade) {}
        } else if input != UnsafePointer(output) {
            output.update(from: input, count: frameCount * 2)
        }
        if tap != 0 {
            analyzer.checkClip(output, count: frameCount)
            if tap < 0 { analyzer.capture(output, count: frameCount, source: tap) }
        }
    }
}
