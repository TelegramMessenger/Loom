import Foundation
import LoomCore

extension Radii {
    init(_ corners: SIMD4<Double>) {
        tl = corners.x
        tr = corners.y
        br = corners.z
        bl = corners.w
    }

    var corners: SIMD4<Double> { SIMD4(tl, tr, br, bl) }
}

extension LoomMatchedPlace {
    init(_ pose: Affine, _ size: CGSize, _ radii: Radii, opacity: Double) {
        self.init(frame: pose.bounds(CGRect(origin: .zero, size: size)), radii: radii.corners * pose.magnitude, opacity: opacity)
    }

    func start(of end: Shown, in host: Canvas, into screen: Affine) -> Shown? {
        guard let back = host.t.then(screen).inverse, host.alpha > 0 else { return nil }
        let box = back.bounds(frame), turn = end.turn, sx = turn.sx == 0 ? 1 : turn.sx, sy = turn.sy == 0 ? 1 : turn.sy
        func unscaled(_ middle: CGFloat, _ length: CGFloat, _ scale: Double, _ offset: Double, _ anchor: CGFloat) -> (origin: Double, length: Double) {
            let length = Double(length) / abs(scale), anchor = Double(anchor)
            return (Double(middle) - offset - length * (anchor + (0.5 - anchor) * scale), length)
        }
        let x = unscaled(box.midX, box.width, sx, turn.x, turn.anchor.x), y = unscaled(box.midY, box.height, sy, turn.y, turn.anchor.y)
        var start = end
        start.frame = CGRect(x: x.origin, y: y.origin, width: x.length, height: y.length)
        start.radii = Radii(radii * (back.magnitude / abs(sx * sy).squareRoot()))
        start.opacity = min(1, opacity / host.alpha)
        return start.isInPlace(of: end) ? nil : start
    }
}

extension Shown {
    func isInPlace(of end: Shown) -> Bool {
        let a = frame, b = end.frame, corners = radii.corners - end.radii.corners
        let gaps = [Double(a.minX - b.minX), Double(a.minY - b.minY), Double(a.width - b.width), Double(a.height - b.height), corners.x, corners.y, corners.z, corners.w]
        return gaps.allSatisfy { abs($0) < 0.01 } && abs(opacity - end.opacity) < 0.001
    }
}
