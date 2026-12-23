import Foundation
import LoomCore
import LoomGeometry

public func floorToScreenPixels(_ value: CGFloat) -> CGFloat {
    floorToScreenPixels(System.backingScale, value)
}

public extension CGSize {
    func multipliedByScreenScale() -> CGSize {
        let scale = System.backingScale
        return CGSize(width: width * scale, height: height * scale)
    }
}

public extension LoomPixelImage {
    var backingSize: CGSize { systemSize }
    var size: CGSize { pixelSize }
    var systemSize: CGSize { CGSize(width: CGFloat(width) / scale, height: CGFloat(height) / scale) }
    var scale: CGFloat { System.backingScale }
}

public enum DisplayColorTarget {
    case window
    case viewer
}
