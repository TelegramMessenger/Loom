import Foundation
import LoomGeometry
#if canImport(QuartzCore)
import QuartzCore
#endif

package struct LoomLayerLook {
    package static let opaqueBlack = LoomCGColor(srgbRed: 0, green: 0, blue: 0, alpha: 1)

    package var backgroundColor: LoomCGColor?
    package var borderWidth: CGFloat = 0
    package var borderColor: LoomCGColor? = LoomLayerLook.opaqueBlack
    package var cornerRadius: CGFloat = 0
    package var maskedCorners: LoomCACornerMask = [.layerMinXMinYCorner, .layerMaxXMinYCorner, .layerMinXMaxYCorner, .layerMaxXMaxYCorner]
    package var cornerCurve: LoomCALayerCornerCurve = .circular
    package var shadowColor: LoomCGColor? = LoomLayerLook.opaqueBlack
    package var shadowOpacity: Float = 0
    package var shadowRadius: CGFloat = 3
    package var shadowOffset = CGSize(width: 0, height: -3)
    package var shadowPath: LoomCGPath?
    package var contents: Any?
    package var contentsGravity: LoomCALayerContentsGravity = .resize
    package var contentsScale: CGFloat = 1
    package var contentsRect = CGRect(x: 0, y: 0, width: 1, height: 1)
    package var contentsCenter = CGRect(x: 0, y: 0, width: 1, height: 1)
    package var minificationFilter: LoomCALayerContentsFilter = .linear
    package var magnificationFilter: LoomCALayerContentsFilter = .linear
    package var minificationFilterBias: Float = 0
    package var allowsGroupOpacity = true
    package var allowsEdgeAntialiasing = true
    package var edgeAntialiasingMask: LoomCAEdgeAntialiasingMask = [.layerLeftEdge, .layerRightEdge, .layerBottomEdge, .layerTopEdge]
    package var isOpaque = false
    package var shouldRasterize = false
    package var rasterizationScale: CGFloat = 1
}
