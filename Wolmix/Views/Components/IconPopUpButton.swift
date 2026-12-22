import AppKit
import SwiftUI

/// Native AppKit NSPopUpButton wrapper that reliably renders custom NSImage icons
/// (both template vector shapes and full-color app icons) in the button face and every NSMenuItem.
/// SwiftUI's `Menu` strips non-SF-Symbol `Image(nsImage:)` from menu items on macOS.
struct IconPopUpButton<ID: Hashable>: NSViewRepresentable {
    struct Item: Equatable {
        let id: ID
        let title: String
        let image: NSImage?

        static func == (lhs: Self, rhs: Self) -> Bool {
            lhs.id == rhs.id && lhs.title == rhs.title && lhs.image === rhs.image
        }
    }

    let items: [Item]
    @Binding var selection: ID
    var controlSize: NSControl.ControlSize = .small
    var accessibilityLabelText: String = ""

    func makeCoordinator() -> Coordinator {
        Coordinator(selection: $selection)
    }

    func makeNSView(context: Context) -> NSPopUpButton {
        let button = NSPopUpButton(frame: .zero, pullsDown: false)
        button.controlSize = controlSize
        button.font = NSFont.systemFont(ofSize: NSFont.systemFontSize(for: controlSize))
        button.target = context.coordinator
        button.action = #selector(Coordinator.changed(_:))
        button.setContentHuggingPriority(.defaultHigh, for: .horizontal)
        button.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        if !accessibilityLabelText.isEmpty {
            button.setAccessibilityLabel(accessibilityLabelText)
        }
        context.coordinator.sync(button: button, items: items, selection: selection)
        return button
    }

    func updateNSView(_ nsView: NSPopUpButton, context: Context) {
        context.coordinator.selection = $selection
        if nsView.controlSize != controlSize {
            nsView.controlSize = controlSize
            nsView.font = NSFont.systemFont(ofSize: NSFont.systemFontSize(for: controlSize))
        }
        if !accessibilityLabelText.isEmpty {
            nsView.setAccessibilityLabel(accessibilityLabelText)
        }
        context.coordinator.sync(button: nsView, items: items, selection: selection)
    }

    @MainActor
    final class Coordinator: NSObject {
        var selection: Binding<ID>
        private var lastItems: [Item] = []

        init(selection: Binding<ID>) {
            self.selection = selection
        }

        func sync(button: NSPopUpButton, items: [Item], selection: ID) {
            if items != lastItems {
                lastItems = items
                let menu = NSMenu()
                menu.autoenablesItems = false
                for (index, item) in items.enumerated() {
                    let menuItem = NSMenuItem(title: item.title, action: nil, keyEquivalent: "")
                    menuItem.image = item.image
                    menuItem.tag = index
                    menu.addItem(menuItem)
                }
                button.menu = menu
            }
            if let idx = items.firstIndex(where: { $0.id == selection }) {
                if button.indexOfSelectedItem != idx {
                    button.selectItem(at: idx)
                }
            } else if !items.isEmpty, button.indexOfSelectedItem < 0 {
                button.selectItem(at: 0)
            }
        }

        @objc func changed(_ sender: NSPopUpButton) {
            let idx = sender.indexOfSelectedItem
            guard lastItems.indices.contains(idx) else { return }
            sender.window?.makeFirstResponder(nil)
            selection.wrappedValue = lastItems[idx].id
        }
    }
}
