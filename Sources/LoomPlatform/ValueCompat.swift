#if canImport(UIKit)
import UIKit

extension NSValue {
    package convenience init(point: CGPoint) { self.init(cgPoint: point) }
    package convenience init(rect: CGRect) { self.init(cgRect: rect) }
    package convenience init(size: CGSize) { self.init(cgSize: size) }
    package var pointValue: CGPoint { cgPointValue }
    package var rectValue: CGRect { cgRectValue }
    package var sizeValue: CGSize { cgSizeValue }
}
#endif
