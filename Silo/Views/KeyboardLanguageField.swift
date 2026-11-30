import SwiftUI
import UIKit

/// A text field that asks the keyboard for the silo's language instead of the
/// one the device is set to. iOS keeps the keyboard itself a system setting, so
/// this can only succeed for languages the user has added in Settings; when it
/// cannot, the keyboard falls back to its usual mode.
final class SiloTextField: UITextField {
    /// BCP-47 language prefix, such as "fr" or "pt".
    var keyboardLanguage: String? {
        didSet {
            guard oldValue != keyboardLanguage else { return }
            reloadInputViews()
        }
    }

    override var textInputMode: UITextInputMode? {
        guard let language = keyboardLanguage?.lowercased() else { return super.textInputMode }
        let matches = UITextInputMode.activeInputModes.filter { mode in
            (mode.primaryLanguage ?? "").lowercased().hasPrefix(language)
        }
        // A silo in Canada or Brazil wants that region's keyboard first, then
        // any keyboard in the same language.
        let regional = matches.first { mode in
            guard let tag = mode.primaryLanguage?.lowercased() else { return false }
            return tag.contains(language + "-") && !tag.hasPrefix("en-")
        }
        return regional ?? matches.first ?? super.textInputMode
    }
}

struct KeyboardLanguageField: UIViewRepresentable {
    @Binding var text: String
    var placeholder: String
    var language: String?
    @Binding var isFocused: Bool
    var onSubmit: () -> Void

    func makeUIView(context: Context) -> SiloTextField {
        let field = SiloTextField()
        field.placeholder = placeholder
        field.font = .preferredFont(forTextStyle: .subheadline)
        field.borderStyle = .none
        field.backgroundColor = .clear
        field.autocapitalizationType = .none
        field.autocorrectionType = .no
        field.spellCheckingType = .no
        field.keyboardType = .webSearch
        field.returnKeyType = .go
        field.textContentType = .URL
        field.clearButtonMode = .never
        field.delegate = context.coordinator
        field.addTarget(context.coordinator,
                        action: #selector(Coordinator.textChanged(_:)),
                        for: .editingChanged)
        field.setContentHuggingPriority(.defaultLow, for: .horizontal)
        field.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        return field
    }

    func updateUIView(_ field: SiloTextField, context: Context) {
        context.coordinator.parent = self
        field.keyboardLanguage = language
        if field.text != text {
            field.text = text
        }
        if isFocused, !field.isFirstResponder {
            field.becomeFirstResponder()
        } else if !isFocused, field.isFirstResponder {
            field.resignFirstResponder()
        }
    }

    func makeCoordinator() -> Coordinator {
        Coordinator(self)
    }

    final class Coordinator: NSObject, UITextFieldDelegate {
        var parent: KeyboardLanguageField

        init(_ parent: KeyboardLanguageField) {
            self.parent = parent
        }

        @objc func textChanged(_ field: UITextField) {
            parent.text = field.text ?? ""
        }

        func textFieldDidBeginEditing(_ textField: UITextField) {
            parent.isFocused = true
        }

        func textFieldDidEndEditing(_ textField: UITextField) {
            parent.isFocused = false
        }

        func textFieldShouldReturn(_ textField: UITextField) -> Bool {
            parent.onSubmit()
            return true
        }

        func textFieldShouldClear(_ textField: UITextField) -> Bool {
            parent.text = ""
            return true
        }
    }
}
