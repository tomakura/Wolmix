import AppKit
import SwiftUI

/// Local window-scoped keyboard shortcut bridge for Undo (⌘Z), Redo (⇧⌘Z), and Delete/Backspace.
/// Automatically yields to an actively edited NSTextView field editor so text input is never hijacked.
struct EditorKeyboardMonitor: NSViewRepresentable {
    var isActive: Bool
    var onUndo: () -> Bool
    var onRedo: () -> Bool
    var onDelete: (() -> Bool)? = nil

    func makeNSView(context: Context) -> HostView {
        let view = HostView()
        view.update(isActive: isActive, onUndo: onUndo, onRedo: onRedo, onDelete: onDelete)
        return view
    }

    func updateNSView(_ nsView: HostView, context: Context) {
        nsView.update(isActive: isActive, onUndo: onUndo, onRedo: onRedo, onDelete: onDelete)
    }

    static func dismantleNSView(_ nsView: HostView, coordinator: ()) {
        nsView.uninstall()
    }

    final class HostView: NSView {
        private var monitor: Any?
        private var isActive = false
        private var onUndo: () -> Bool = { false }
        private var onRedo: () -> Bool = { false }
        private var onDelete: (() -> Bool)?

        func update(
            isActive: Bool,
            onUndo: @escaping () -> Bool,
            onRedo: @escaping () -> Bool,
            onDelete: (() -> Bool)?
        ) {
            self.isActive = isActive
            self.onUndo = onUndo
            self.onRedo = onRedo
            self.onDelete = onDelete
            if isActive { install() } else { uninstall() }
        }

        private func install() {
            guard monitor == nil else { return }
            monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
                guard let self, self.isActive, let window = self.window,
                      event.window === window else {
                    return event
                }
                return self.handle(event, in: window) ? nil : event
            }
        }

        /// Handles ⌘Z / ⇧⌘Z / Delete. Exposed internally so unit tests can drive real NSEvents directly.
        func handle(_ event: NSEvent, in window: NSWindow) -> Bool {
            guard isActive else { return false }
            // Yield only when the user is actively editing inside a text field.
            if let textView = window.firstResponder as? NSTextView, textView.isEditable {
                return false
            }
            let mods = event.modifierFlags.intersection([.command, .shift, .option, .control])
            let chars = event.charactersIgnoringModifiers?.lowercased() ?? ""
            let isZKey = event.keyCode == 6 || chars == "z"
            if mods == [.command], isZKey {
                return onUndo()
            }
            if mods == [.command, .shift], isZKey {
                return onRedo()
            }
            if mods.isEmpty, (event.keyCode == 51 || event.keyCode == 117) {
                return onDelete?() ?? false
            }
            return false
        }

        func uninstall() {
            if let monitor {
                NSEvent.removeMonitor(monitor)
                self.monitor = nil
            }
        }

        deinit {
            MainActor.assumeIsolated {
                uninstall()
            }
        }
    }
}
