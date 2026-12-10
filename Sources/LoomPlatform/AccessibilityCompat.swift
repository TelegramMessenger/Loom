#if os(macOS)
import AppKit

public typealias LoomAccessibilityRole = NSAccessibility.Role
#elseif canImport(UIKit)
import UIKit

extension UIAccessibilityElement {
    package func setAccessibilityParent(_ parent: Any?) {
        accessibilityContainer = parent.map { $0 as AnyObject }
    }

    package func accessibilityParent() -> Any? {
        accessibilityContainer
    }
}

extension UIAccessibilityCustomAction {
    package convenience init(name: String, handler: @escaping () -> Bool) {
        self.init(name: name, actionHandler: { _ in handler() })
    }
}
#endif
