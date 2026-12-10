#if canImport(UIKit)
import UIKit

extension UIWindow {
    package var backingScaleFactor: CGFloat { screen.scale }

    package var isVisible: Bool { !isHidden }

    package var firstResponder: UIResponder? {
        guard isKeyWindow, let application = sequence(first: self as UIResponder, next: { $0.next }).first(where: { $0 is UIApplication }) as? UIApplication else {
            return Self.firstResponder(in: self)
        }
        let probe = LoomFirstResponderProbe()
        application.sendAction(#selector(UIResponder.loomReportFirstResponder(_:)), to: nil, from: probe, for: nil)
        guard let found = probe.found else { return nil }
        if found.isFirstResponder, hosts(found) { return found }
        guard found is UIViewController || (found is UIView && !(found is UIWindow)) else { return nil }
        return Self.firstResponder(in: self)
    }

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

    package func hosts(_ responder: UIResponder) -> Bool {
        switch responder {
        case let view as UIView: return view === self || view.window === self
        case let controller as UIViewController: return controller.viewIfLoaded?.window === self
        default: return false
        }
    }

    private static func firstResponder(in view: UIView) -> UIResponder? {
        if view.isFirstResponder { return view }
        for subview in view.subviews {
            if let found = firstResponder(in: subview) { return found }
        }
        return nil
    }
}

private final class LoomFirstResponderProbe: NSObject {
    weak var found: UIResponder?
}

extension UIResponder {
    @objc fileprivate func loomReportFirstResponder(_ sender: Any?) {
        (sender as? LoomFirstResponderProbe)?.found = self
    }
}
#endif
