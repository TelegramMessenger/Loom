#if !os(macOS)
import UIKit

extension UIWindow {
    package var backingScaleFactor: CGFloat { screen.scale }

    package var isVisible: Bool { !isHidden }

    package var firstResponder: UIResponder? { Self.firstResponder(in: self) }

    package func convertPoint(fromScreen point: CGPoint) -> CGPoint {
        convert(point, from: screen.coordinateSpace)
    }

    package func convertPoint(toScreen point: CGPoint) -> CGPoint {
        convert(point, to: screen.coordinateSpace)
    }

    package func convertFromScreen(_ rect: CGRect) -> CGRect {
        convert(rect, from: screen.coordinateSpace)
    }

    package func convertToScreen(_ rect: CGRect) -> CGRect {
        convert(rect, to: screen.coordinateSpace)
    }

    @discardableResult
    package func makeFirstResponder(_ responder: UIResponder?) -> Bool {
        guard let responder else { return endEditing(true) }
        return responder.becomeFirstResponder()
    }

    private static func firstResponder(in view: UIView) -> UIResponder? {
        if view.isFirstResponder { return view }
        for subview in view.subviews {
            if let found = firstResponder(in: subview) { return found }
        }
        return nil
    }
}
#endif
