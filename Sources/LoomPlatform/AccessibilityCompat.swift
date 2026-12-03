#if !os(macOS)
import UIKit

extension UIAccessibilityElement {
    package func setAccessibilityParent(_ parent: Any?) {
        accessibilityContainer = parent.map { $0 as AnyObject }
    }
}
#endif
