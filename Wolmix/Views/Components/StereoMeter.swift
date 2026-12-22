import SwiftUI

struct MeterSource {
    let uid: String
    let read: @MainActor () -> SIMD2<Float>
}

struct StereoMeter: View {
    let source: MeterSource?
    @State private var left = MeterEnvelope()
    @State private var right = MeterEnvelope()

    var body: some View {
        Canvas { context, size in
            let h = (size.height - 2) / 2
            for (i, channel) in [left, right].enumerated() {
                let rect = CGRect(x: 0, y: CGFloat(i) * (h + 2), width: size.width, height: h)
                context.fill(Path(rect), with: .color(.secondary.opacity(0.23)))
                for (lo, hi, tint) in [(0.0, 0.8, Color.green), (0.8, 0.95, .yellow), (0.95, 1, .red)] {
                    let end = min(hi, Double(channel.level))
                    guard end > lo else { continue }
                    let segment = CGRect(x: lo * size.width, y: rect.minY, width: (end - lo) * size.width, height: h)
                    context.fill(Path(segment), with: .color(tint))
                }
                if channel.peak > 0 {
                    let x = max(0, CGFloat(channel.peak) * size.width - 2)
                    context.fill(Path(CGRect(x: x, y: rect.minY, width: 2, height: h)),
                                 with: .color(channel.peak >= 1 ? .red : .primary))
                }
            }
        }
        .frame(height: 8)
        .accessibilityElement()
        .accessibilityLabel("ステレオレベル")
        .accessibilityValue(Text(verbatim: "L \(db(left))   R \(db(right)) dBFS"))
        .help("上段は左、下段は右。目盛りは−60〜0 dBFS、縦線はピークです。")
        .task(id: source?.uid) {
            left = MeterEnvelope()
            right = MeterEnvelope()
            guard let source else { return }
            _ = source.read()
            var last = ProcessInfo.processInfo.systemUptime
            while !Task.isCancelled {
                do { try await Task.sleep(for: .seconds(DesignTokens.Timing.vuMeterUpdateInterval)) }
                catch { return }
                let now = ProcessInfo.processInfo.systemUptime
                let levels = source.read()
                let dt = Float(now - last)
                last = now
                left.advance(amplitude: levels.x, seconds: dt)
                right.advance(amplitude: levels.y, seconds: dt)
            }
        }
    }

    private func db(_ channel: MeterEnvelope) -> String {
        channel.level > 0 ? String(Int(((channel.level - 1) * 60).rounded())) : "−∞"
    }
}
