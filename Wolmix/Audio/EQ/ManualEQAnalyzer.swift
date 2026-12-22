import Accelerate
import Synchronization

/// Audio writes synchronized rolling mono windows for both pre-EQ and post-EQ,
/// plus lock-free stereo peak meters. A single pending snapshot pair bounds UI backlog.
nonisolated final class ManualEQAnalyzer: @unchecked Sendable {
    static let size = 4096
    let tap = Atomic<Int>(0)
    private let clipped = Atomic(false)
    private let inputLeftPeak = Atomic<UInt32>(0)
    private let inputRightPeak = Atomic<UInt32>(0)
    private let outputLeftPeak = Atomic<UInt32>(0)
    private let outputRightPeak = Atomic<UInt32>(0)

    private let ready = Atomic<Int>(0)
    private let preRing = UnsafeMutablePointer<Float>.allocate(capacity: size)
    private let postRing = UnsafeMutablePointer<Float>.allocate(capacity: size)
    private let preSnapshot = UnsafeMutablePointer<Float>.allocate(capacity: size)
    private let postSnapshot = UnsafeMutablePointer<Float>.allocate(capacity: size)
    private var source = 0
    private var cursor = 0
    private var filled = 0
    private var blockStartCursor = 0
    private var generation = 0
    private var legacyBefore = false
    private let window = vDSP.window(ofType: Float.self, usingSequence: .hanningDenormalized,
                                     count: ManualEQAnalyzer.size, isHalfWindow: false)
    private let fft = vDSP.FFT<DSPSplitComplex>(log2n: 12, radix: .radix2, ofType: DSPSplitComplex.self)!

    init() {
        preRing.initialize(repeating: 0, count: Self.size)
        postRing.initialize(repeating: 0, count: Self.size)
        preSnapshot.initialize(repeating: 0, count: Self.size)
        postSnapshot.initialize(repeating: 0, count: Self.size)
    }

    deinit {
        preRing.deallocate()
        postRing.deallocate()
        preSnapshot.deallocate()
        postSnapshot.deallocate()
    }

    func start(before: Bool = false) {
        legacyBefore = before
        generation += 1
        tap.store(before ? generation : -generation, ordering: .releasing)
    }

    func stop() { tap.store(0, ordering: .releasing) }

    func takeStereoInputPeaks() -> SIMD2<Float> {
        SIMD2(Float(bitPattern: inputLeftPeak.exchange(0, ordering: .relaxed)),
              Float(bitPattern: inputRightPeak.exchange(0, ordering: .relaxed)))
    }

    func takeStereoOutputPeaks() -> SIMD2<Float> {
        SIMD2(Float(bitPattern: outputLeftPeak.exchange(0, ordering: .relaxed)),
              Float(bitPattern: outputRightPeak.exchange(0, ordering: .relaxed)))
    }

    /// Combined max peak of input (x) and output (y) across both channels.
    func takeLevels() -> SIMD2<Float> {
        let inStereo = takeStereoInputPeaks()
        let outStereo = takeStereoOutputPeaks()
        return SIMD2(max(inStereo.x, inStereo.y), max(outStereo.x, outStereo.y))
    }

    func takeClip() -> Bool { clipped.exchange(false, ordering: .relaxed) }

    /// Called on the audio thread immediately BEFORE EQ processing.
    func capturePre(_ input: UnsafePointer<Float>, count: Int, source: Int) {
        if self.source != source {
            self.source = source
            filled = 0
            cursor = 0
        }
        blockStartCursor = cursor
        var maxL: Float = 0
        var maxR: Float = 0
        var idx = cursor
        for i in 0..<count {
            let l = input[2 * i]
            let r = input[2 * i + 1]
            let al = abs(l)
            let ar = abs(r)
            if al > maxL { maxL = al }
            if ar > maxR { maxR = ar }
            preRing[idx] = (l + r) * 0.5
            idx += 1
            if idx == Self.size { idx = 0 }
        }
        if maxL > 0 { inputLeftPeak.max(maxL.bitPattern, ordering: .relaxed) }
        if maxR > 0 { inputRightPeak.max(maxR.bitPattern, ordering: .relaxed) }
    }

    /// Called on the audio thread immediately AFTER EQ processing on the same block.
    func capturePost(_ output: UnsafePointer<Float>, count: Int, source: Int) {
        var maxL: Float = 0
        var maxR: Float = 0
        var idx = blockStartCursor
        for i in 0..<count {
            let l = output[2 * i]
            let r = output[2 * i + 1]
            let al = abs(l)
            let ar = abs(r)
            if al > maxL { maxL = al }
            if ar > maxR { maxR = ar }
            postRing[idx] = (l + r) * 0.5
            idx += 1
            if idx == Self.size { idx = 0 }
        }
        if maxL > 0 { outputLeftPeak.max(maxL.bitPattern, ordering: .relaxed) }
        if maxR > 0 { outputRightPeak.max(maxR.bitPattern, ordering: .relaxed) }
        if max(maxL, maxR) >= 1 { clipped.store(true, ordering: .relaxed) }

        cursor = idx
        filled = min(Self.size, filled + count)
        guard filled == Self.size, ready.load(ordering: .acquiring) == 0 else { return }
        let tail = Self.size - cursor
        preSnapshot.update(from: preRing + cursor, count: tail)
        (preSnapshot + tail).update(from: preRing, count: cursor)
        postSnapshot.update(from: postRing + cursor, count: tail)
        (postSnapshot + tail).update(from: postRing, count: cursor)
        ready.store(source, ordering: .releasing)
    }

    /// Computes both pre-EQ and post-EQ FFT magnitude spectra (in dBFS) from the exact same frame window.
    /// Called at display cadence, never on the audio thread.
    @MainActor func spectrumPair() -> (pre: [Float], post: [Float])? {
        let tag = ready.load(ordering: .acquiring)
        guard tag != 0 else { return nil }
        defer { ready.store(0, ordering: .releasing) }
        guard tag == tap.load(ordering: .acquiring) else { return nil }
        return (computeFFT(preSnapshot), computeFFT(postSnapshot))
    }

    /// Convenience for single-spectrum callers (returns pre if started with `before: true`, else post).
    @MainActor func spectrum() -> [Float]? {
        guard let pair = spectrumPair() else { return nil }
        return legacyBefore ? pair.pre : pair.post
    }

    @MainActor private func computeFFT(_ buffer: UnsafePointer<Float>) -> [Float] {
        let n = Self.size / 2
        var real = [Float](repeating: 0, count: n)
        var imag = real
        for i in 0..<n {
            real[i] = buffer[2 * i] * window[2 * i]
            imag[i] = buffer[2 * i + 1] * window[2 * i + 1]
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
