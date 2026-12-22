import Foundation
import LoomGeometry

public enum LoomModalMorphGeometry {
    public static let blankSampleSide = 8
    public static let blankAlphaThreshold: UInt8 = 8

    public static func cgScreenRect(nsRect: CGRect, primaryScreenHeight: CGFloat?) -> CGRect {
        let primaryHeight = primaryScreenHeight ?? nsRect.maxY
        return CGRect(x: nsRect.minX, y: primaryHeight - nsRect.maxY, width: nsRect.width, height: nsRect.height)
    }

    public static func snapshotPixelSize(boundsSize: CGSize, scale: CGFloat) -> (width: Int, height: Int)? {
        let width = Int((boundsSize.width * scale).rounded())
        let height = Int((boundsSize.height * scale).rounded())
        guard width > 0, height > 0 else { return nil }
        return (width, height)
    }

    public static func isMostlyBlank(
        pixels: Data,
        width: Int = blankSampleSide,
        height: Int = blankSampleSide,
        bytesPerRow: Int,
        alphaThreshold: UInt8 = blankAlphaThreshold
    ) -> Bool {
        guard width > 0, height > 0, bytesPerRow >= width * 4 else { return false }
        let needed = (height - 1) * bytesPerRow + width * 4
        guard pixels.count >= needed else { return false }
        for row in 0..<height {
            let start = row * bytesPerRow
            for col in 0..<width where pixels[start + col * 4 + 3] >= alphaThreshold {
                return false
            }
        }
        return true
    }

    public static func controlShape<Node, Corners>(
        root: Node,
        allCorners: Corners,
        coverageRatio: CGFloat = 0.7,
        boundsSize: (Node) -> CGSize,
        overrideRadius: (Node) -> CGFloat?,
        providedShape: (Node) -> (radius: CGFloat, corners: Corners)?,
        layerCornerRadius: (Node) -> CGFloat,
        children: (Node) -> [Node]
    ) -> (radius: CGFloat, corners: Corners) {
        let rootSize = boundsSize(root)
        let circle = min(rootSize.width, rootSize.height) / 2
        guard circle > 0 else {
            return (0, allCorners)
        }
        let threshold = min(rootSize.width, rootSize.height) * coverageRatio
        func scan(_ node: Node) -> (CGFloat, Corners) {
            if let radius = overrideRadius(node) {
                let nodeSize = boundsSize(node)
                return (max(0, min(radius, min(nodeSize.width, nodeSize.height) / 2)), allCorners)
            }
            if let provided = providedShape(node) {
                return (provided.radius, provided.corners)
            }
            var radius = layerCornerRadius(node)
            var corners = allCorners
            for sub in children(node) {
                let subSize = boundsSize(sub)
                guard min(subSize.width, subSize.height) >= threshold else { continue }
                let hit = scan(sub)
                if hit.0 > radius {
                    radius = hit.0
                    corners = hit.1
                }
            }
            return (radius, corners)
        }
        let hit = scan(root)
        return (min(circle, hit.0), hit.1)
    }
}
