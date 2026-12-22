import Accelerate
import Synchronization

/// Audio writes a rolling mono window. A single pending snapshot bounds the UI backlog.
nonisolated final class ManualEQAnalyzer: @unchecked Sendable {
    static let size = 4096
    let tap = Atomic<Int>(0)
    private let clipped = Atomic(false)
    private let inputPeak = Atomic<UInt32>(0)
    private let outputPeak = Atomic<UInt32>(0)

    func recordInput(_ samples: UnsafePointer<Float>, count: Int) {
        var peak: Float = 0
        vDSP_maxmgv(samples, 1, &peak, vDSP_Length(count * 2))
        inputPeak.max(peak.bitPattern, ordering: .relaxed)
    }

    func takeLevels() -> SIMD2<Float> {
        SIMD2(Float(bitPattern: inputPeak.exchange(0, ordering: .relaxed)),
              Float(bitPattern: outputPeak.exchange(0, ordering: .relaxed)))
    }
    private let ready = Atomic<Int>(0)
    private let ring = UnsafeMutablePointer<Float>.allocate(capacity: size)
    private let snapshot = UnsafeMutablePointer<Float>.allocate(capacity: size)
    private var source = 0
    private var cursor = 0
    private var filled = 0
    private var generation = 0
    private let window = vDSP.window(ofType: Float.self, usingSequence: .hanningDenormalized,
                                          count: ManualEQAnalyzer.size, isHalfWindow: false)
    private let fft = vDSP.FFT<DSPSplitComplex>(log2n: 12, radix: .radix2, ofType: DSPSplitComplex.self)!

    deinit {
        ring.deallocate()
        snapshot.deallocate()
    }

    func start(before: Bool) {
        generation += 1
        tap.store(before ? generation : -generation, ordering: .releasing)
    }

    func stop() { tap.store(0, ordering: .releasing) }

    func checkClip(_ samples: UnsafePointer<Float>, count: Int) {
        var peak: Float = 0
        vDSP_maxmgv(samples, 1, &peak, vDSP_Length(count * 2))
        outputPeak.max(peak.bitPattern, ordering: .relaxed)
        if peak >= 1 { clipped.store(true, ordering: .relaxed) }
    }

    func takeClip() -> Bool { clipped.exchange(false, ordering: .relaxed) }

    func capture(_ input: UnsafePointer<Float>, count: Int, source: Int) {
        if self.source != source {
            self.source = source
            filled = 0
            cursor = 0
        }
        for i in stride(from: 0, to: count * 2, by: 2) {
            ring[cursor] = (input[i] + input[i+1]) * 0.5
            cursor = (cursor + 1) % Self.size
        }
        filled = min(Self.size, filled + count)
        guard filled == Self.size, ready.load(ordering: .acquiring) == 0 else { return }
        snapshot.update(from: ring + cursor, count: ManualEQAnalyzer.size - cursor)
        (snapshot + (Self.size - cursor)).update(from: ring, count: cursor)
        ready.store(source, ordering: .releasing)
    }

    /// Called at display cadence, never on the audio thread.
    @MainActor func spectrum() -> [Float]? {
        let tag = ready.load(ordering: .acquiring)
        guard tag != 0 else { return nil }
        defer { ready.store(0, ordering: .releasing) }
        guard tag == tap.load(ordering: .acquiring) else { return nil }
        let n = Self.size / 2
        var real = [Float](repeating: 0, count: n)
        var imag = real
        for i in 0..<n {
            real[i] = snapshot[2*i] * window[2*i]
            imag[i] = snapshot[2*i+1] * window[2*i+1]
        }
        real.withUnsafeMutableBufferPointer { r in
            imag.withUnsafeMutableBufferPointer { i in
                var split = DSPSplitComplex(realp: r.baseAddress!, imagp: i.baseAddress!)
                fft.forward(input: split, output: &split)
            }
        }
        real[0] *= 0.5
        imag[0] = 0
        return zip(real, imag).map { 20 * log10f(max(1e-6, hypotf($0, $1) / Float(n))) }
    }
}
