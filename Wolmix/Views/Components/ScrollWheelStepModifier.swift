import AppKit
import SwiftUI

/// Reference-type holder so a long-lived `NSEvent` local monitor always reads and
/// writes the latest SwiftUI `Binding` across view re-renders while hover stays active.
@MainActor
final class ScrollWheelBindingBox<V: BinaryFloatingPoint> {
    var binding: Binding<V>
    var range: ClosedRange<V>
    var sensitivity: V
    private var monitor: Any?

    init(binding: Binding<V>, range: ClosedRange<V>, sensitivity: V) {
        self.binding = binding
        self.range = range
        self.sensitivity = sensitivity
    }

    func handle(
        deltaY: CGFloat,
        hasPreciseDeltas: Bool,
        isDirectionInverted: Bool,
        isMomentumTail: Bool
    ) {
        let current = binding.wrappedValue
        var next = current
        ScrollWheelStep.apply(
            deltaY: deltaY,
            hasPreciseDeltas: hasPreciseDeltas,
            isDirectionInverted: isDirectionInverted,
            isMomentumTail: isMomentumTail,
            value: &next,
            sensitivity: sensitivity,
            in: range
        )
        // Only invoke the Binding setter when the value actually changed so zero-delta,
        // horizontal, momentum-tail, or clamped events never trigger side effects (e.g. unmute).
        if next != current {
            binding.wrappedValue = next
        }
    }

    func handle(_ event: NSEvent) {
        handle(
            deltaY: event.scrollingDeltaY,
            hasPreciseDeltas: event.hasPreciseScrollingDeltas,
            isDirectionInverted: event.isDirectionInvertedFromDevice,
            isMomentumTail: event.momentumPhase != []
        )
    }

    func install() {
        guard monitor == nil else { return }
        monitor = NSEvent.addLocalMonitorForEvents(matching: .scrollWheel) { [weak self] event in
            guard let self else { return event }
            self.handle(event)
            return nil
        }
    }

    func uninstall() {
        if let token = monitor {
            NSEvent.removeMonitor(token)
        }
        monitor = nil
    }
}

struct ScrollWheelStepModifier<V: BinaryFloatingPoint>: ViewModifier {
    @Binding var value: V
    let range: ClosedRange<V>
    let sensitivity: V
    var onBox: ((ScrollWheelBindingBox<V>) -> Void)? = nil

    @State private var box: ScrollWheelBindingBox<V>

    init(value: Binding<V>, range: ClosedRange<V>, sensitivity: V, onBox: ((ScrollWheelBindingBox<V>) -> Void)? = nil) {
        self._value = value
        self.range = range
        self.sensitivity = sensitivity
        self.onBox = onBox
        self._box = State(initialValue: ScrollWheelBindingBox(binding: value, range: range, sensitivity: sensitivity))
    }

    func body(content: Content) -> some View {
        // Read `value` so SwiftUI's dependency graph tracks upstream @Observable / @State changes
        // and always refreshes `box.binding` while the hover monitor stays installed.
        let _ = value
        box.binding = $value
        box.range = range
        box.sensitivity = sensitivity
        onBox?(box)
        return content
            .onHover { hovering in
                if hovering {
                    box.install()
                } else {
                    box.uninstall()
                }
            }
            .onReceive(NotificationCenter.default.publisher(for: NSApplication.didResignActiveNotification)) { _ in
                box.uninstall()
            }
            .onReceive(NotificationCenter.default.publisher(for: NSWindow.willCloseNotification)) { _ in
                box.uninstall()
            }
            .onDisappear { box.uninstall() }
    }
}

extension View {
    /// Smooth scroll-wheel adjustment with a default tuning of "200-pt trackpad swipe ≈ full range."
    func scrollWheelStep<V: BinaryFloatingPoint>(
        _ value: Binding<V>,
        in range: ClosedRange<V>
    ) -> some View {
        let span = range.upperBound - range.lowerBound
        return modifier(ScrollWheelStepModifier(value: value, range: range, sensitivity: span / 200))
    }
}
