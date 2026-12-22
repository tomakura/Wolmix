import SwiftUI

struct EQDialScale {
    let limits: ClosedRange<Double>

    func fraction(_ value: Double) -> Double {
        let lo = limits.lowerBound, hi = limits.upperBound
        if lo < 0 && hi > 0 {
            return 0.5 + 0.5 * value / (value < 0 ? -lo : hi)
        }
        return lo > 0 ? log(value / lo) / log(hi / lo) : (value - lo) / (hi - lo)
    }

    func arc(_ value: Double) -> ClosedRange<Double> {
        let origin = limits.lowerBound < 0 ? fraction(0) : 0
        let end = fraction(value)
        return (min(origin, end) * 0.75)...(max(origin, end) * 0.75)
    }

    func value(_ position: Double) -> Double {
        let t = max(0, min(1, position))
        let lo = limits.lowerBound, hi = limits.upperBound
        if lo < 0 && hi > 0 {
            return (2 * t - 1) * (t < 0.5 ? -lo : hi)
        }
        return lo > 0 ? lo * pow(hi / lo, t) : lo + t * (hi - lo)
    }
}

struct GainControl: View {
    @Environment(\.colorScheme) private var scheme
    let title: LocalizedStringKey
    @Binding var value: Float
    let limits: ClosedRange<Double>

    var body: some View {
        EQDial(unit: "dB", value: Binding(get: { Double(value) }, set: { proposed in
            if proposed.isFinite {
                value = Float(min(limits.upperBound, max(limits.lowerBound, proposed)))
            }
        }), limits: limits, tint: scheme == .light ? .teal.mix(with: .black, by: 0.35) : .cyan, title: title)
        .help("上下にドラッグして調整。Shiftで微調整、ダブルクリックで0 dBに戻します。")
    }
}

/// Compact rotary gain knob for per-app continuous boost (0.0 dB to +12.0 dB, 0.1 dB resolution).
/// Backed by linear multiplier 1.0...4.0 for full compatibility with saved profiles.
struct AppGainKnob: View {
    @Environment(\.colorScheme) private var scheme
    let appName: String
    @Binding var multiplier: Float

    @State private var dragState: (origin: Double, travel: CGFloat)?

    private static let maxDB: Double = 12.0

    private var gainDB: Double {
        let m = max(1.0, min(4.0, Double(multiplier)))
        let db = 20.0 * log10(m)
        return min(Self.maxDB, max(0.0, (db * 10).rounded() / 10))
    }

    private var fraction: Double {
        gainDB / Self.maxDB
    }

    private var isBoosted: Bool {
        gainDB >= 0.05
    }

    private var tint: Color {
        scheme == .light ? .teal.mix(with: .black, by: 0.35) : .cyan
    }

    private func setDB(_ db: Double) {
        let clamped = min(Self.maxDB, max(0.0, (db * 10).rounded() / 10))
        multiplier = clamped < 0.05 ? 1.0 : Float(min(4.0, pow(10.0, clamped / 20.0)))
    }

    private var dbLabel: String {
        isBoosted ? String(format: "+%.1f", gainDB) : "0.0"
    }

    var body: some View {
        HStack(spacing: 4) {
            ZStack {
                Circle()
                    .trim(from: 0, to: 0.75)
                    .stroke(.primary.opacity(0.22), lineWidth: 2)
                    .rotationEffect(.degrees(135))
                if isBoosted {
                    Circle()
                        .trim(from: 0, to: fraction * 0.75)
                        .stroke(tint, lineWidth: 2)
                        .rotationEffect(.degrees(135))
                }
                Circle()
                    .fill(.primary.opacity(0.12))
                    .padding(2.5)
                Capsule()
                    .fill(.primary)
                    .frame(width: 1.5, height: 5.5)
                    .offset(y: -5)
                    .rotationEffect(.degrees(-135 + fraction * 270))
            }
            .frame(width: 20, height: 20)
            .contentShape(Circle())
            .onTapGesture(count: 2) { setDB(0) }
            .gesture(
                DragGesture(minimumDistance: 1)
                    .onChanged { drag in
                        if dragState == nil {
                            dragState = (fraction, NSEvent.modifierFlags.contains(.shift) ? 720 : 160)
                        }
                        if let dragState {
                            let nextFrac = max(0, min(1, dragState.origin - drag.translation.height / dragState.travel))
                            setDB(nextFrac * Self.maxDB)
                        }
                    }
                    .onEnded { _ in dragState = nil }
            )
            .scrollWheelStep(
                Binding(get: { gainDB }, set: { setDB($0) }),
                in: 0.0...Self.maxDB
            )

            Text(verbatim: "\(dbLabel)dB")
                .font(.system(size: 10, weight: isBoosted ? .semibold : .regular).monospacedDigit())
                .foregroundStyle(isBoosted ? DesignTokens.Colors.textPrimary : DesignTokens.Colors.textSecondary)
                .lineLimit(1)
                .fixedSize(horizontal: true, vertical: false)
                .frame(minWidth: 44, alignment: .trailing)
                .onTapGesture(count: 2) { setDB(0) }
        }
        .accessibilityElement()
        .accessibilityLabel("\(appName)のゲイン")
        .accessibilityValue("\(dbLabel) dB")
        .accessibilityAdjustableAction { dir in
            setDB(gainDB + (dir == .increment ? 0.5 : -0.5))
        }
        .help("アプリ別ゲイン（0〜+12 dB）：上下ドラッグまたはスクロールで微調整、Shiftで精密調整、ダブルクリックで 0 dB に戻します。")
    }
}

struct EQDial: View {
    let unit: String
    @Binding var value: Double
    let limits: ClosedRange<Double>
    let tint: Color
    var title: LocalizedStringKey? = nil
    private var label: Text {
        if let title { return Text(title) }
        switch unit {
        case "Hz": return Text("周波数 (Hz)")
        case "dB": return Text("ゲイン (dB)")
        case "Q": return Text("帯域幅 (Q)")
        default: return Text(unit)
        }
    }
    private var compact: Bool { title != nil }
    private var diameter: CGFloat { compact ? 34 : 56 }
    private var stroke: CGFloat { compact ? 2 : 3 }
    @State private var dragState: (origin: Double, travel: CGFloat)?

    private var scale: EQDialScale { EQDialScale(limits: limits) }
    private var fraction: Double { scale.fraction(value) }
    private func adjust(_ position: Double) {
        let proposed = scale.value(position)
        value = unit == "dB" ? (proposed * 10).rounded() / 10 : proposed
    }

    var body: some View {
        HStack(spacing: compact ? 9 : 12) {
            ZStack {
                Circle().trim(from: 0, to: 0.75).stroke(.primary.opacity(0.20), lineWidth: stroke)
                    .rotationEffect(.degrees(135))
                let arc = scale.arc(value)
                Circle().trim(from: arc.lowerBound, to: arc.upperBound).stroke(tint, lineWidth: stroke)
                    .rotationEffect(.degrees(135))
                if limits.contains(0) {
                    Rectangle().fill(.primary).frame(width: 1, height: 5).offset(y: -diameter / 2)
                }
                Circle().fill(.primary.opacity(0.12)).padding(compact ? 3 : 5)
                Capsule().fill(.primary).frame(width: 2, height: diameter * 0.24).offset(y: -diameter / 4)
                    .rotationEffect(.degrees(-135 + fraction * 270))
            }.frame(width: diameter, height: diameter).contentShape(Circle())
            .onTapGesture(count: 2) {
                NSApp.keyWindow?.makeFirstResponder(nil)
                value = limits.contains(0) ? 0 : (unit == "Hz" ? 1000 : 1)
            }
            .gesture(DragGesture(minimumDistance: 1).onChanged { drag in
                // Releasing Shift before the mouse must not cause a sudden gain jump.
                if dragState == nil {
                    NSApp.keyWindow?.makeFirstResponder(nil)
                    dragState = (fraction, NSEvent.modifierFlags.contains(.shift) ? 900 : 180)
                }
                if let dragState { adjust(dragState.origin - drag.translation.height / dragState.travel) }
            }.onEnded { _ in dragState = nil })
            .accessibilityElement().accessibilityLabel(label)
            .accessibilityValue(Text(value.formatted()))
            .accessibilityAdjustableAction { adjust(fraction + ($0 == .increment ? 0.01 : -0.01)) }
            if let title {
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).font(.caption).foregroundStyle(.secondary)
                    HStack(spacing: 3) {
                        TextField(title, value: $value, format: .number.precision(.fractionLength(1)))
                            .textFieldStyle(.plain).monospacedDigit().font(.body.weight(.medium))
                            .fixedSize().frame(minWidth: 24).accessibilityLabel(Text(title))
                            .onSubmit { NSApp.keyWindow?.makeFirstResponder(nil) }
                        Text("dB").font(.caption).foregroundStyle(.secondary)
                    }
                }
            } else {
                VStack(alignment: .leading, spacing: 4) {
                    label.font(.caption.bold()).foregroundStyle(.primary)
                    TextField(unit, value: $value, format: .number.grouping(.never).precision(.fractionLength(unit == "Q" ? 2 : (unit == "Hz" ? 0 : 1))))
                        .textFieldStyle(.plain).font(.system(size: 17, weight: .medium, design: .monospaced))
                        .frame(width: 84).accessibilityLabel(label)
                        .onSubmit { NSApp.keyWindow?.makeFirstResponder(nil) }
                }
            }
        }
    }
}
