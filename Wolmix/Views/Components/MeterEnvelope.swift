import Foundation

struct MeterEnvelope: Equatable {
    private(set) var level: Float = 0
    private(set) var peak: Float = 0
    private var hold: Float = 0

    // Map -60...0 dBFS to the track. A short hold makes brief overloads visible.
    mutating func advance(amplitude: Float, seconds: Float) {
        let sample = amplitude.isFinite && amplitude > 0 ? max(0, min(1, 1 + log10(amplitude) / 3)) : 0
        level = max(sample, level - seconds * 0.6)
        if sample >= peak && sample > 0 {
            peak = sample
            hold = 0.6
        } else {
            let elapsed = max(0, seconds - hold)
            hold = max(0, hold - seconds)
            peak = max(level, peak - elapsed * 0.4)
        }
    }
}
