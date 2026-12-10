#if canImport(UIKit)
import UIKit

extension UITextField {
    package var stringValue: String {
        get { text ?? "" }
        set { text = newValue }
    }

    package var placeholderAttributedString: NSAttributedString? {
        get { attributedPlaceholder }
        set { attributedPlaceholder = newValue }
    }

    package func currentEditor() -> UIResponder? {
        isEditing ? self : nil
    }
}
#endif
