#if !os(macOS)
import UIKit

extension UIWindow {
    package var backingScaleFactor: CGFloat { screen.scale }

    package var isVisible: Bool { !isHidden }

    package func convertToScreen(_ rect: CGRect) -> CGRect {
        convert(rect, to: screen.coordinateSpace)
    }

    package func convertFromScreen(_ rect: CGRect) -> CGRect {
        convert(rect, from: screen.coordinateSpace)
    }

    @discardableResult
    package func makeFirstResponder(_ responder: UIResponder?) -> Bool {
        guard let responder else { return endEditing(true) }
        return responder.becomeFirstResponder()
    }
}
#endif
