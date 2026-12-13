import AppKit
import SwiftUI
import LungfishCore

@MainActor
struct AppKitTextField: NSViewRepresentable {
    @Binding var text: String
    var placeholder: String
    var accessibilityIdentifier: String?
    var isPrimaryQuery = false
    var onSubmit: (() -> Void)?

    func makeNSView(context: Context) -> NSTextField {
        let textField = isPrimaryQuery ? InitialQueryField() : NSTextField()
        textField.delegate = context.coordinator
        textField.placeholderString = placeholder
        if isPrimaryQuery {
            textField.isBezeled = true
            textField.bezelStyle = .roundedBezel
            textField.focusRingType = .exterior
            textField.usesSingleLineMode = true
            textField.cell?.isScrollable = true
            textField.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
            textField.setContentHuggingPriority(.defaultLow, for: .horizontal)
            textField.setAccessibilityLabel("Search SRA runs")
        } else {
            textField.isBordered = false
            textField.drawsBackground = false
            textField.focusRingType = .none
        }
        textField.font = .systemFont(ofSize: NSFont.systemFontSize)
        textField.lineBreakMode = .byTruncatingTail
        textField.cell?.sendsActionOnEndEditing = false
        textField.target = context.coordinator
        textField.action = #selector(Coordinator.textFieldAction(_:))
        if let accessibilityIdentifier {
            textField.setAccessibilityIdentifier(accessibilityIdentifier)
        }
        return textField
    }

    private final class InitialQueryField: NSTextField {
        private var requestedFocus = false

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            guard let window, !requestedFocus else { return }
            requestedFocus = true
            window.initialFirstResponder = self
            window.makeFirstResponder(self)
        }
    }

    func updateNSView(_ nsView: NSTextField, context: Context) {
        if nsView.stringValue != text {
            nsView.stringValue = text
        }
        if nsView.placeholderString != placeholder {
            nsView.placeholderString = placeholder
        }
        if nsView.accessibilityIdentifier() != accessibilityIdentifier {
            nsView.setAccessibilityIdentifier(accessibilityIdentifier)
        }
    }

    func makeCoordinator() -> Coordinator {
        Coordinator(self)
    }

    @MainActor
    final class Coordinator: NSObject, NSTextFieldDelegate {
        var parent: AppKitTextField

        init(_ parent: AppKitTextField) {
            self.parent = parent
        }

        func controlTextDidChange(_ obj: Notification) {
            guard let textField = obj.object as? NSTextField else { return }
            parent.text = textField.stringValue
        }

        @objc func textFieldAction(_ sender: NSTextField) {
            parent.onSubmit?()
        }
    }
}
