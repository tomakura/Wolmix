import AppKit
import SwiftUI

struct ScrollWheelStepModifier<V: BinaryFloatingPoint>: ViewModifier {
    @Binding var value: V
    let range: ClosedRange<V>
    let sensitivity: V

    @State private var monitor: Any?

    func body(content: Content) -> some View {
        content
            .onHover { hovering in
                if hovering {
                    install()
                } else {
                    uninstall()
                }
            }
            .onDisappear { uninstall() }
    }

    private func install() {
        monitor = NSEvent.addLocalMonitorForEvents(matching: .scrollWheel) { event in
            var next = value
            ScrollWheelStep.apply(
                event: event,
                value: &next,
                sensitivity: sensitivity,
                in: range
            )
            // Only invoke the Binding setter when the value actually changed so zero-delta,
            // horizontal, momentum-tail, or clamped events never trigger side effects (e.g. unmute).
            if next != value {
                value = next
            }
            return nil
        }
    }

    private func uninstall() {
        if let token = monitor {
            NSEvent.removeMonitor(token)
        }
        monitor = nil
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
