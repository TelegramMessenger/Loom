#if LOOM_PORTABLE
import Foundation
import LoomCore
import LoomGeometry

public protocol LoomDrawingContext: AnyObject {
    var boundingBoxOfClipPath: CGRect { get }
    func saveGState()
    func restoreGState()
    func translateBy(x: CGFloat, y: CGFloat)
    func scaleBy(x: CGFloat, y: CGFloat)
    func concatenate(_ transform: CGAffineTransform)
    func clip(to rect: CGRect)
    func setFillColor(_ color: LoomColor)
    func fill(_ rect: CGRect)
}
#endif
