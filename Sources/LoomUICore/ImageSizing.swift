import LoomGeometry

public protocol LoomImageSizing: AnyObject {
    func handles(_ name: String) -> Bool
    func imageSize(_ name: String, scale: CGFloat) -> CGSize?
}
