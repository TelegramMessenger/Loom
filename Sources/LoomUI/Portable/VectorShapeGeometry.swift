import Foundation
import LoomCore
import LoomGeometry

struct VectorStrokeStyle {
    let width: CGFloat
    let miterLimit: CGFloat
    let dash: [NSNumber]?
    let dashPhase: CGFloat

    init?(_ node: VectorNode, in content: VectorContent, transform: CGAffineTransform, dash: [NSNumber]?, dashPhase: CGFloat) {
        guard let scale = Self.uniformScale(transform) else { return nil }
        width = CGFloat(node.strokeWidth) * scale
        miterLimit = CGFloat(node.miter)
        if let dash {
            self.dash = dash
            self.dashPhase = dashPhase
        } else if node.dashCount > 0 {
            self.dash = content.dashes[Int(node.dashStart)..<Int(node.dashStart + node.dashCount)].map { NSNumber(value: Double(CGFloat($0) * scale)) }
            self.dashPhase = CGFloat(node.dashOffset) * scale
        } else {
            self.dash = nil
            self.dashPhase = 0
        }
    }

    func reach(mitered: Bool) -> CGFloat {
        width / 2 * max(mitered ? miterLimit : 1, CGFloat(2).squareRoot())
    }

    private static func uniformScale(_ t: CGAffineTransform) -> CGFloat? {
        let sx = hypot(t.a, t.b), sy = hypot(t.c, t.d)
        guard sx > 0, abs(sx - sy) <= sx * 1e-4, abs(t.a * t.c + t.b * t.d) <= sx * sy * 1e-4 else { return nil }
        return sx
    }
}

struct VectorInk {
    private var area = CGRect.null

    mutating func add(fill outline: CGRect) {
        area = area.union(outline)
    }

    mutating func add(stroke outline: CGRect, reach: CGFloat) {
        area = area.union(outline.insetBy(dx: -reach, dy: -reach))
    }

    func overflows(_ bounds: CGRect) -> Bool {
        !bounds.insetBy(dx: -0.01, dy: -0.01).contains(area)
    }
}

extension VectorContent {
    func clipTransform(_ index: Int32, of node: Int, pathBounds: (Int) -> CGRect?) -> CGAffineTransform? {
        let clip = clips[Int(index)], own = transform(clip.transform)
        if clip.userSpace { return own }
        let box = objectBounds(node, pathBounds)
        guard !box.isNull, box.width > 0, box.height > 0 else { return nil }
        return own.concatenating(CGAffineTransform(a: box.width, b: 0, c: 0, d: box.height, tx: box.minX, ty: box.minY))
    }

    private func objectBounds(_ index: Int, _ pathBounds: (Int) -> CGRect?) -> CGRect {
        let node = nodes[index]
        if !node.group { return pathBounds(index) ?? .null }
        var bounds = CGRect.null
        var next = index + 1
        while next < Int(node.end) {
            let child = nodes[next]
            var box = objectBounds(next, pathBounds)
            if !box.isNull { box = box.applying(transform(child.transform)) }
            bounds = bounds.union(box)
            next = Int(child.end)
        }
        return bounds
    }
}
