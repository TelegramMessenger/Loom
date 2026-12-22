import Foundation

public struct LoomScrollBendStrip: Equatable, Sendable {
    public let bounds: CGRect
    public let position: CGPoint
    public let transform: LoomTransform3D
    public let portalFrame: CGRect

    public init(bounds: CGRect, position: CGPoint, transform: LoomTransform3D, portalFrame: CGRect) {
        self.bounds = bounds
        self.position = position
        self.transform = transform
        self.portalFrame = portalFrame
    }
}

public struct LoomScrollBendLayout: Equatable, Sendable {
    public static let depth: CGFloat = 25
    public static let lead: CGFloat = 4
    public static let fade: CGFloat = 6
    public static let stripCount = 8
    public static let maskStepCount = 5
    public static let perspective: CGFloat = 1 / 240

    public static let maskLocations: [Double] = (0 ... maskStepCount).map { Double($0) / Double(maskStepCount) }
    public static let maskAlphas: [CGFloat] = (0 ... maskStepCount).map {
        let stop = CGFloat($0) / CGFloat(maskStepCount)
        return 1 - stop * stop
    }
    public static let maskStartPoint = CGPoint(x: 0, y: 1 - fade / depth)
    public static let maskEndPoint = CGPoint(x: 0, y: 1)

    public let viewportFrame: CGRect
    public let clipFrame: CGRect
    public let edgeFrame: CGRect
    public let edgeMaskFrame: CGRect
    public let stripLength: CGFloat
    public let strips: [LoomScrollBendStrip]

    public init(size: CGSize, depth: CGFloat = LoomScrollBendLayout.depth, lead: CGFloat = LoomScrollBendLayout.lead, stripCount: Int = LoomScrollBendLayout.stripCount, perspective: CGFloat = LoomScrollBendLayout.perspective) {
        let start = max(0, size.height - depth + lead)
        let full = CGRect(origin: .zero, size: size)
        viewportFrame = full
        clipFrame = CGRect(x: 0, y: 0, width: size.width, height: start)
        edgeFrame = CGRect(x: 0, y: size.height - depth, width: size.width, height: depth)
        edgeMaskFrame = CGRect(origin: .zero, size: edgeFrame.size)
        guard stripCount > 0 else {
            stripLength = 0
            strips = []
            return
        }
        let step = CGFloat.pi / 2 / CGFloat(stripCount)
        let length = 2 * sin(step / 2) * depth
        stripLength = length
        strips = (0 ..< stripCount).map { index in
            let angle = CGFloat(index) * step
            var transform = LoomTransform3D.identity
            transform.m34 = perspective
            transform = transform.translatedBy(x: 0, y: sin(angle) * depth, z: (1 - cos(angle)) * depth)
            transform = transform.rotatedBy(angle: angle + step / 2, x: 1, y: 0, z: 0)
            return LoomScrollBendStrip(
                bounds: CGRect(x: 0, y: 0, width: size.width, height: length),
                position: CGPoint(x: size.width / 2, y: lead),
                transform: transform,
                portalFrame: full.offsetBy(dx: 0, dy: -start - CGFloat(index) * length)
            )
        }
    }
}
