import Foundation
import LoomCore

extension Screen {
    public func absoluteFrame(_ element: Element) -> CGRect {
        window(element).bounds(CGRect(origin: .zero, size: element.frame.size)).offsetBy(dx: -element.style.offsetX, dy: -element.style.offsetY)
    }

    public func element(withId id: String) -> Element? {
        if runtime.root.style.id == id { return runtime.root }
        return runtime.root.descendant(id: id)
    }
}
