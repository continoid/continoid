import AppKit
import SwiftUI

/// Inline searches keep the window's existing shortcuts and results UI. AppKit handles
/// the field editor, focus ring, cancel button and accessibility actions.
struct MacSearchField: View {
    let prompt: String
    @Binding var text: String
    @Binding var focused: Bool
    var label: String? = nil
    var large = false
    @Environment(\.snapshotRendering) private var snapshot

    var body: some View {
        if snapshot {
            Label(text.isEmpty ? prompt : text, systemImage: "magnifyingglass")
                .lineLimit(1)
                .foregroundStyle(text.isEmpty ? Color.secondary : .primary)
                .padding(.horizontal, 8)
                .frame(maxWidth: .infinity, minHeight: large ? 32 : 24, alignment: .leading)
                .background(Color(nsColor: .textBackgroundColor), in: RoundedRectangle(cornerRadius: 6))
                .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(focused ? Color.accentColor : .clear))
        } else {
            Field(parent: self)
                .frame(maxWidth: .infinity)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private struct Field: NSViewRepresentable {
        let parent: MacSearchField

        func makeCoordinator() -> Coordinator { Coordinator(parent) }

        func makeNSView(context: Context) -> NSSearchField {
            let field = NSSearchField()
            field.delegate = context.coordinator
            field.sendsSearchStringImmediately = true
            field.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
            field.setContentHuggingPriority(.defaultLow, for: .horizontal)
            return field
        }

        func updateNSView(_ field: NSSearchField, context: Context) {
            let coordinator = context.coordinator
            coordinator.parent = parent
            field.placeholderString = parent.prompt
            field.setAccessibilityLabel(parent.label ?? parent.prompt)
            field.controlSize = parent.large ? .large : .regular
            field.font = .systemFont(ofSize: NSFont.systemFontSize(for: field.controlSize))
            field.isEnabled = context.environment.isEnabled
            if field.stringValue != parent.text, (field.currentEditor() as? NSTextView)?.hasMarkedText() != true {
                field.stringValue = parent.text
            }
            // A refresh from the model must never steal focus from another control.
            if parent.focused && !coordinator.lastFocus {
                DispatchQueue.main.async { [weak field, weak coordinator] in
                    guard let field, coordinator?.parent.focused == true else { return }
                    field.window?.makeFirstResponder(field)
                }
            }
            coordinator.lastFocus = parent.focused
        }

        final class Coordinator: NSObject, NSSearchFieldDelegate {
            var parent: MacSearchField
            var lastFocus = false
            init(_ parent: MacSearchField) { self.parent = parent }

            func controlTextDidBeginEditing(_ notification: Notification) {
                lastFocus = true
                parent.focused = true
            }

            func controlTextDidEndEditing(_ notification: Notification) {
                lastFocus = false
                parent.focused = false
            }

            func controlTextDidChange(_ notification: Notification) {
                guard let field = notification.object as? NSSearchField else { return }
                parent.text = field.stringValue
            }

            func searchFieldDidEndSearching(_ sender: NSSearchField) {
                if sender.stringValue.isEmpty { parent.text = "" }
            }
        }
    }
}
