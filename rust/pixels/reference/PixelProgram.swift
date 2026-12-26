import Foundation
import LoomCore
import LoomGeometry
@testable import LoomUI

struct PixelProgram {
    private(set) var numbers: [Double] = []
    private(set) var images: [LoomPixelGrid] = []
    private var masks: [LoomPictureDrawing.Mask] = []

    mutating func add(_ drawing: LoomPictureDrawing, width: Int, height: Int) {
        let base = CGAffineTransform(a: drawing.scale, b: 0, c: 0, d: -drawing.scale, tx: 0, ty: CGFloat(height))
        for step in drawing.steps { add(step, transform: step.transform.concatenating(base), base: base, width: width, height: height) }
    }

    mutating func add(_ step: LoomPictureDrawing.Step, transform: CGAffineTransform, base: CGAffineTransform, width: Int, height: Int) {
        if step.masks != masks {
            masks = step.masks
            numbers += [1, Double(masks.count)]
            for mask in masks { add(mask, transform: mask.transform.concatenating(base), width: width, height: height) }
        }
        numbers += [0, Double([.normal, .copy, .softLight, .sourceIn, .destinationIn, .destinationOut, .difference].firstIndex(of: step.blend)!), Double(step.opacity)]
        switch step.content {
        case let .clear(rect):
            numbers.append(0)
            add(transform)
            add(0, rect, transform)
        case let .fill(color, rect):
            numbers.append(1)
            add(color)
            add(transform)
            add(0, rect, transform)
        case let .ellipse(color, rect):
            numbers.append(1)
            add(color)
            add(transform)
            add(1, rect, transform)
        case let .ellipseStroke(color, rect, line):
            let hasHole = min(rect.width, rect.height) > line
            numbers.append(2)
            add(color)
            numbers.append(hasHole ? 1 : 0)
            add(transform)
            add(1, line > 0 ? rect.insetBy(dx: line / -2, dy: line / -2) : .zero, transform)
            if hasHole { add(1, rect.insetBy(dx: line / 2, dy: line / 2), transform) }
        case let .image(image, rect, quality):
            numbers.append(3)
            add(image, rect, quality, transform, width: width, height: height)
        case let .gradient(colors, locations, start, end):
            numbers.append(4)
            add(transform)
            numbers += [start.x, start.y, end.x, end.y].map { Double($0) } + [Double(colors.count)]
            colors.forEach { add($0) }
            numbers += [Double(locations?.count ?? 0)] + (locations ?? []).map { Double($0) }
        case .line: preconditionFailure()
        }
    }

    private mutating func add(_ mask: LoomPictureDrawing.Mask, transform: CGAffineTransform, width: Int, height: Int) {
        if case let .image(image, quality) = mask.shape {
            numbers.append(1)
            add(image, mask.rect, quality, transform, width: width, height: height)
            return
        }
        numbers.append(0)
        add(transform)
        switch mask.shape {
        case let .roundedRect(radius): add(2, mask.rect, transform, radius: radius)
        case let .path(data, box): add(PathPoints(data, box: box, in: mask.rect), evenOdd: false)
        case .image: break
        }
    }

    mutating func add(_ path: PathPoints?, evenOdd: Bool) {
        numbers += [3, evenOdd ? 1 : 0, Double(path?.count ?? 0)] + (path?.numbers ?? [])
    }

    mutating func add(_ transform: CGAffineTransform) {
        for place in [transform, transform.inverted()] { numbers += [place.a, place.b, place.c, place.d, place.tx, place.ty].map { Double($0) } }
    }

    private mutating func add(bounds rect: CGRect) {
        numbers += [rect.minX, rect.minY, rect.maxX, rect.maxY, rect.midX, rect.midY, rect.width, rect.height].map { Double($0) }
    }

    private mutating func add(frame rect: CGRect) {
        numbers += [rect.minX, rect.minY, rect.maxX, rect.maxY].map { Double($0) }
    }

    mutating func add(_ kind: Int, _ rect: CGRect, _ transform: CGAffineTransform, radius: CGFloat? = nil) {
        numbers.append(Double(kind))
        if let radius { numbers.append(Double(radius)) }
        add(bounds: rect)
        add(frame: rect.applying(transform))
    }

    private mutating func add(_ image: LoomPixelImage, _ rect: CGRect, _ quality: LoomPictureDrawing.Quality, _ transform: CGAffineTransform, width: Int, height: Int) {
        add(transform)
        add(bounds: rect)
        add(frame: rect.applying(transform))
        numbers.append([LoomPictureDrawing.Quality.none: 1, .low: 2, .medium: 3][quality] ?? 0)
        let visible = LoomShapeCoverage(.rect(rect), transform: transform)?.visible(in: width, height)
        add(frame: visible?.applying(transform.inverted()) ?? .zero)
        numbers.append(Double(images.count))
        if visible != nil, let grid = LoomPixelGrid(image) { images.append(grid) }
    }

    private mutating func add(_ color: LoomColor?) {
        guard let parts = color?.components, let first = parts.first, let alpha = parts.last, parts.count > 1 else { return numbers += [0, 0, 0, 1] }
        numbers += (parts.count == 4 ? [parts[2], parts[1], first, alpha] : [first, first, first, alpha]).map { Double(Float($0)) }
    }
}

final class PathPoints: LoomPathSink {
    private(set) var numbers: [Double] = []
    private(set) var count = 0
    private let place: CGAffineTransform
    private var start = CGPoint.zero
    private var last = CGPoint.zero

    init?(_ data: String, box: CGSize, in rect: CGRect) {
        guard box.width > 0, box.height > 0 else { return nil }
        place = CGAffineTransform(a: rect.width / box.width, b: 0, c: 0, d: -(rect.height / box.height), tx: rect.minX, ty: rect.maxY)
        guard LoomPathData.parse(data, into: self) else { return nil }
    }

    private func add(_ kind: Int, _ points: [CGPoint]) {
        count += 1
        numbers.append(Double(kind))
        for point in points { numbers += [Double(point.x), Double(point.y)] }
        if let end = points.last { last = end }
    }

    func pathMove(_ point: CGPoint) {
        add(0, [point.applying(place)])
        start = last
    }

    func pathLine(_ point: CGPoint) { add(1, [point.applying(place)]) }

    func pathCurve(_ point: CGPoint, control1: CGPoint, control2: CGPoint) {
        add(2, [control1.applying(place), control2.applying(place), point.applying(place)])
    }

    func pathQuad(_ point: CGPoint, control: CGPoint) {
        let from = last.applying(place.inverted())
        pathCurve(point, control1: CGPoint(x: (from.x + control.x * 2) / 3, y: (from.y + control.y * 2) / 3), control2: CGPoint(x: (point.x + control.x * 2) / 3, y: (point.y + control.y * 2) / 3))
    }

    func pathClose() {
        add(3, [])
        last = start
    }
}
