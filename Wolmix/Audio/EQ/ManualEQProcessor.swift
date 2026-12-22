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
    struct Protection: Equatable, Sendable {
        var autoHeadroom: Bool = false
        var speakerProtection: Bool = false

        static let off = Protection()
    }

    /// Mac built-in speaker acoustic protection filter: 75 Hz 2nd-order Butterworth high-pass
    /// prevents micro-driver over-excursion and sub-bass buzzing without thinning speech/music body.
    static let speakerProtectionFilter = AutoEQFilter(
        type: .highPass,
        frequency: 75,
        gainDB: 0,
        q: 0.7071
    )

    /// Computes the negative gain compensation (in dB, always <= 0) needed so the combined EQ +
    /// preamp response does not exceed 0 dB across the audible band.
    static func autoHeadroomDB(
        for profile: AutoEQProfile?,
        sampleRate: Double,
        speakerProtection: Bool = false
    ) -> Double {
        var bands = profile?.manualBands(sampleRate: sampleRate) ?? []
        if speakerProtection {
            bands.insert(speakerProtectionFilter, at: 0)
        }
        let preamp = Double(min(24, max(-24, profile?.preampDB ?? 0)))
        guard !bands.isEmpty || preamp > 0 else { return 0 }

        let upper = min(20_000.0, sampleRate / 2 - 1)
        guard upper > 20 else { return min(0, -preamp) }

        let coefficients = BiquadMath.coefficientsForAutoEQFilters(
            bands, sampleRate: sampleRate, profileOptimizedRate: sampleRate
        )

        func responseDB(_ hz: Double) -> Double {
            let w = 2 * Double.pi * hz / sampleRate
            let c = cos(w), s = sin(w)
            func power(_ a: Double, _ b: Double, _ d: Double) -> Double {
                let real = (a + d) * c + b
                let imag = (a - d) * s
                return max(1e-24, real * real + imag * imag)
            }
            var db = preamp
            for i in stride(from: 0, to: coefficients.count, by: 5) {
                db += 10 * log10(power(coefficients[i], coefficients[i+1], coefficients[i+2])
                                 / power(1, coefficients[i+3], coefficients[i+4]))
            }
            return db
        }

        var maxDB = 0.0
        let steps = 128
        for i in 0...steps {
            let hz = 20.0 * pow(upper / 20.0, Double(i) / Double(steps))
            let db = responseDB(hz)
            if db > maxDB { maxDB = db }
        }
        // Also sample exact band center frequencies so narrow high-Q peaks are never missed.
        for band in bands {
            let hz = min(upper, max(20.0, band.frequency))
            let db = responseDB(hz)
            if db > maxDB { maxDB = db }
        }
        // Extra safety margin (-0.3 dB) when Mac speaker protection is also active.
        if speakerProtection && maxDB > 0 {
            return -(maxDB + 0.3)
        }
        return maxDB > 0 ? -maxDB : 0
    }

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
        let softLimit: Bool

        init(_ profile: AutoEQProfile?, protection: Protection, rate: Double) {
            self.rate = rate
            self.softLimit = protection.autoHeadroom || protection.speakerProtection
            var bands = profile?.manualBands(sampleRate: rate) ?? []
            if protection.speakerProtection {
                bands.insert(ManualEQProcessor.speakerProtectionFilter, at: 0)
            }
            let preampDB = Double(min(24, max(-24, profile?.preampDB ?? 0)))
            let headroomDB = (protection.autoHeadroom || protection.speakerProtection)
                ? ManualEQProcessor.autoHeadroomDB(
                    for: profile,
                    sampleRate: rate,
                    speakerProtection: protection.speakerProtection
                )
                : 0
            gain = pow(10, (preampDB + headroomDB) / 20)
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
    private var protection: Protection = .off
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

    func updateProfile(_ profile: AutoEQProfile?, protection: Protection? = nil) {
        let nextProtection = protection ?? self.protection
        guard self.profile != profile || self.protection != nextProtection else { return }
        self.profile = profile
        self.protection = nextProtection
        rebuild()
    }

    func updateProtection(_ protection: Protection) {
        guard self.protection != protection else { return }
        self.protection = protection
        rebuild()
    }

    private func rebuild() {
        dispatchPrecondition(condition: .onQueue(.main))
        if let current { retired.append(current) }
        if profile != nil || protection.speakerProtection {
            current = Cascade(profile, protection: protection, rate: sampleRate)
        } else {
            current = nil
        }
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
        if tap != 0 { analyzer.capturePre(input, count: frameCount, source: tap) }
        if let pointer = published.load(ordering: .sequentiallyConsistent) {
            let start = clock_gettime_nsec_np(CLOCK_UPTIME_RAW)
            let cascade = Unmanaged<Cascade>.fromOpaque(pointer).takeUnretainedValue()
            let limit = cascade.softLimit
            for i in stride(from: 0, to: frameCount * 2, by: 2) {
                var x = SIMD2(Double(input[i]), Double(input[i+1])) * cascade.gain
                for j in cascade.sections.indices { x = cascade.sections[j].tick(x) }
                let l = Float(x.x)
                let r = Float(x.y)
                output[i] = limit ? SoftLimiter.apply(l) : l
                output[i+1] = limit ? SoftLimiter.apply(r) : r
            }
            let elapsed = clock_gettime_nsec_np(CLOCK_UPTIME_RAW) - start
            load.store(Int(Double(elapsed) * cascade.rate / Double(frameCount) / 1e7), ordering: .relaxed)
            withExtendedLifetime(cascade) {}
        } else if input != UnsafePointer(output) {
            output.update(from: input, count: frameCount * 2)
        }
        if tap != 0 {
            analyzer.capturePost(output, count: frameCount, source: tap)
        }
    }
}
