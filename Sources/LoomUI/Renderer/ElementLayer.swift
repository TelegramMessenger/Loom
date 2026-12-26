import Foundation
import LoomCore

extension Element {
    func drawn<Drawing: AnyObject>(by make: @autoclosure () -> Drawing) -> Drawing {
        if let known = renderObject as? Drawing { return known }
        let made = make()
        renderObject = made
        return made
    }

    var contentPadding: Insets { insetsLayer ? Insets() : style.padding }

    public var layerFrame: CGRect { layerFrame(in: frame) }

    var clickTurnFrame: CGRect { style.flipsForRightToLeft ? frame : layerFrame }

    var frameInLayer: Affine {
        let layer = layerFrame
        return .translation(Double(frame.minX - layer.minX), Double(frame.minY - layer.minY))
    }

    public func layerFrame(in frame: CGRect) -> CGRect {
        guard insetsLayer else { return frame }
        let padding = style.padding
        return CGRect(x: frame.minX + padding.leading, y: frame.minY + padding.top, width: max(0, frame.width - padding.horizontal), height: max(0, frame.height - padding.vertical))
    }
}
