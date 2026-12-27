import Foundation
import LoomCore
import LoomGeometry
import LoomNavigation
@testable import LoomUI

struct LayerLog {
    private(set) var numbers: [Double] = []
    private(set) var images: [LoomPixelGrid] = []

    mutating func add(_ values: Double...) { numbers += values }

    mutating func add(_ transform: LoomTransform) {
        numbers += [transform.a, transform.b, transform.c, transform.d, transform.tx, transform.ty].map { Double($0) }
    }

    mutating func add(edges rect: CGRect) { numbers += [rect.minX, rect.minY, rect.maxX, rect.maxY].map { Double($0) } }

    mutating func add(_ area: (columns: Range<Int>, rows: Range<Int>)) {
        numbers += [area.columns.lowerBound, area.columns.upperBound, area.rows.lowerBound, area.rows.upperBound].map { Double($0) }
    }

    mutating func add(_ color: LoomColor?) {
        let color = LoomLayerRaster.premultiplied(color)
        numbers += [color.x, color.y, color.z, color.w].map { Double($0) }
    }

    mutating func add(round rect: CGRect, _ radius: CGFloat, _ corners: CACornerMask, _ transform: LoomTransform) {
        numbers += [rect.midX, rect.midY, rect.width, rect.height, radius, CGFloat(corners.rawValue), LoomLayerRaster.pixelsPerUnit(transform)].map { Double($0) }
    }

    mutating func add(_ image: LoomPixelImage) {
        numbers.append(Double(images.count))
        images.append(LoomPixelGrid(image)!)
    }

    mutating func add(_ picture: LoomPixelImage, in frame: CGRect, _ transform: LoomTransform) {
        let isUpright = transform.b == 0 && transform.c == 0 && transform.a > 0 && transform.d > 0
        var frame = frame
        if isUpright {
            let corner = LoomLayerRaster.apply(transform, frame.origin)
            frame.origin = LoomLayerRaster.apply(transform.inverted(), CGPoint(x: corner.x.rounded(), y: corner.y.rounded()))
        }
        let box = LoomLayerRaster.box(frame, transform), left = box.minX.rounded(), top = box.minY.rounded()
        if isUpright, [box.minX - left, box.minY - top, box.width - CGFloat(picture.width), box.height - CGFloat(picture.height)].allSatisfy({ abs($0) < 0.001 }) {
            add(15, Double(left), Double(top))
        } else {
            add(16)
            add(edges: box)
            add(edges: frame)
            add(transform.inverted())
            add(round: frame, 0, .all, transform)
        }
        add(picture)
    }

    mutating func add(_ path: LoomShapePath) {
        numbers.append(Double(path.elements.count))
        func add(_ kind: Double, _ points: CGPoint...) { numbers += [kind] + points.flatMap { [Double($0.x), Double($0.y)] } }
        for element in path.elements {
            switch element {
            case let .move(point): add(0, point)
            case let .line(point): add(1, point)
            case let .curve(first, second, end): add(2, first, second, end)
            case .close: add(3)
            }
        }
    }

    mutating func add(_ look: LoomShapeLayer.Look) {
        numbers += [CGFloat(look.cap.rawValue), CGFloat(look.join.rawValue), look.lineWidth, look.miterLimit].map { Double($0) }
    }
}

extension LoomContextInkRaster {
    func draw(_ picture: LoomPixelImage, in frame: CGRect) {
        draw(LoomContextText(nil, pictures: [(picture, frame)], at: .zero), dirtyRect: CGRect(x: -1e30, y: -1e30, width: 2e30, height: 2e30))
    }
}

extension Cases {
    mutating func place(_ side: Double) -> LoomTransform {
        let transform = transform(side)
        return LoomTransform(a: transform.a, b: transform.b, c: transform.c, d: transform.d, tx: transform.tx, ty: transform.ty)
    }

    private func isDrawable(_ rect: CGRect, _ transform: LoomTransform) -> Bool {
        let box = LoomLayerRaster.box(rect, transform)
        return rect.width > 0 && rect.height > 0 && LoomLayerRaster.pixelsPerUnit(transform) > 0 && [box.minX, box.minY, box.maxX, box.maxY].allSatisfy { abs($0) < 1e9 }
    }

    mutating func corners() -> CACornerMask { dice.chance(70) ? .all : CACornerMask(rawValue: UInt(dice.next(16))) }

    mutating func shapePath(_ side: Double) -> LoomShapePath {
        var path = LoomShapePath()
        for _ in 0 ... dice.next(3) {
            let given = rect(side).standardized
            let rect = holds(given) ? given : CGRect(x: 1, y: 2, width: side / 2, height: 3)
            switch dice.next(4) {
            case 0: path.add(rect: rect)
            case 1: path.add(ellipseIn: rect)
            default:
                func point() -> CGPoint { CGPoint(x: dice.length(-4, side + 4), y: dice.length(-4, side + 4)) }
                if dice.chance(90) { path.elements.append(.move(point())) }
                for _ in 0 ... dice.next(6) {
                    if dice.chance(15) { path.elements.append(.close) }
                    path.elements.append(dice.chance(50) ? .line(point()) : .curve(point(), point(), point()))
                }
                if dice.chance(60) { path.elements.append(.close) }
            }
        }
        return path
    }

    mutating func write(_ kind: Int, _ box: [Int], _ log: LayerLog, _ canvas: [UInt8]) {
        output.add([kind] + box)
        output.add(log.numbers)
        output.add([log.images.count])
        for image in log.images {
            output.add([image.width, image.height, image.bytesPerRow])
            output.add(image.pixels)
        }
        output.add(canvas)
    }

    func bytes(_ canvas: LoomLayerCanvas) -> [UInt8] { canvas.pixels.flatMap { [$0.x, $0.y, $0.z, $0.w] } }

    private mutating func round(_ log: inout LayerLog, _ rect: CGRect, _ transform: LoomTransform) -> LoomLayerRaster.Round {
        let radius = CGFloat(dice.pick([0, 0, 2, 7.5, 100, -3])), corners = corners()
        log.add(round: rect, radius, corners, transform)
        return LoomLayerRaster.Round(rect, radius: radius, corners: corners, transform)
    }

    mutating func layers() {
        let width = dice.pick([1, 3, 16, 40, 57]), height = dice.pick([1, 2, 17, 38]), side = Double(max(width, height))
        let left = dice.pick([0, 0, -7, 12]), top = dice.pick([0, 0, -9, 5])
        var stack = [LoomLayerCanvas(covering: CGRect(x: left, y: top, width: width, height: height))!], log = LayerLog()
        for _ in 0 ... dice.next(9) {
            let transform = place(side), last = stack.count - 1, kind = dice.next(12)
            switch kind {
            case 0, 1:
                log.add(1)
                stack.append(stack[last].empty())
            case 2 ... 4 where last > 0:
                let group = stack.removeLast(), given = Float(opacity()), part = kind == 3 ? max(0, min(1, given)) : given
                log.add(Double(kind), Double(part))
                switch kind {
                case 2: stack[last - 1].composite(group, opacity: part)
                case 3: stack[last - 1].cross(from: group, part: part)
                default: stack[last - 1].keep(alphaOf: group)
                }
            case 5:
                let rect = rect(side)
                log.add(5)
                log.add(transform.inverted())
                let round = round(&log, rect, transform)
                stack[last].keep(LoomLayerRaster.coverage(over: stack[last].whole, transform, [round]) { round.coverage($0) })
            case 6, 7:
                let rect = rect(side), hasHole = dice.chance(40), color = color()
                guard isDrawable(rect, transform) else { continue }
                log.add(6, hasHole ? 1 : 0)
                log.add(color)
                log.add(stack[last].covered(LoomLayerRaster.box(rect, transform)))
                log.add(transform.inverted())
                let outer = round(&log, rect, transform)
                if hasHole {
                    let inner = round(&log, rect.insetBy(dx: CGFloat(dice.length(0, 5)), dy: CGFloat(dice.length(0, 5))), transform)
                    stack[last].fill(LoomLayerRaster.premultiplied(color), over: LoomLayerRaster.coverage(rect, transform, on: stack[last], [outer, inner]) { outer.coverage($0) * (1 - inner.coverage($0)) })
                } else {
                    stack[last].fill(LoomLayerRaster.premultiplied(color), over: LoomLayerRaster.coverage(rect, transform, on: stack[last], [outer]) { outer.coverage($0) })
                }
            case 8, 9, 10:
                let picture = image(), rect = dice.chance(40) ? CGRect(x: dice.length(-4, side), y: dice.length(-4, side), width: Double(picture.width), height: Double(picture.height)) : rect(side)
                guard isDrawable(rect, transform) else { continue }
                let nearest = dice.chance(40), tint = dice.chance(25) ? color() : nil, hasClip = dice.chance(40)
                log.add(7, nearest ? 1 : 0, tint == nil ? 0 : 1, hasClip ? 1 : 0)
                log.add(tint)
                log.add(edges: rect)
                log.add(stack[last].covered(LoomLayerRaster.box(rect, transform)))
                log.add(transform.inverted())
                log.add(round: rect, 0, .all, transform)
                let clip = hasClip ? round(&log, self.rect(side), transform) : nil
                log.add(picture)
                LoomLayerRaster.draw(picture, in: rect, into: &stack[last], transform, nearest: nearest, tint: tint, clip: clip)
            default: continue
            }
        }
        write(5, [left, top, width, height], log, stack.flatMap { bytes($0) })
    }

    mutating func drawnLayer() {
        let side = dice.pick([4.0, 17, 40]), area = CGRect(x: dice.length(-5, 5), y: dice.length(-5, 5), width: dice.length(1, side * 1.3), height: dice.length(1, side * 1.3))
        let layer: SimpleLayer, isGradient = dice.chance(50), shapeLayer = LoomShapeLayer(), gradientLayer = LoomGradientLayer()
        if isGradient {
            gradientLayer.type = dice.pick([.axial, .axial, .radial, .conic])
            gradientLayer.colors = (0 ... dice.next(4)).map { _ in color() ?? .black }
            if dice.chance(40) { gradientLayer.locations = (0 ..< gradientLayer.colors!.count).map { _ in NSNumber(value: dice.length(-0.1, 1.1)) } }
            func point() -> CGPoint { CGPoint(x: dice.length(-0.2, 1.2), y: dice.length(-0.2, 1.2)) }
            if dice.chance(60) { (gradientLayer.startPoint, gradientLayer.endPoint) = (point(), dice.chance(5) ? gradientLayer.startPoint : point()) }
            if dice.chance(30) { (gradientLayer.startPoint, gradientLayer.endPoint) = (CGPoint(x: 0, y: 0.5), CGPoint(x: 1, y: 0.5)) }
            gradientLayer.cornerRadius = CGFloat(dice.pick([0, 3, 30]))
            gradientLayer.maskedCorners = corners()
            layer = gradientLayer
        } else {
            shapeLayer.path = shapePath(side)
            shapeLayer.fillColor = dice.chance(70) ? color() : nil
            shapeLayer.strokeColor = dice.chance(60) ? color() : nil
            shapeLayer.lineWidth = CGFloat(dice.pick([0, 0.5, 1, 3, 9]))
            shapeLayer.lineCap = dice.pick([.butt, .round, .square])
            shapeLayer.lineJoin = dice.pick([.miter, .round, .bevel])
            shapeLayer.fillRule = dice.chance(50) ? .evenOdd : .winding
            if dice.chance(40) { (shapeLayer.strokeStart, shapeLayer.strokeEnd) = (CGFloat(dice.length(-0.1, 0.6)), CGFloat(dice.length(0.2, 1.1))) }
            layer = shapeLayer
        }
        layer.frame = CGRect(x: dice.length(-3, 9), y: dice.length(-3, 9), width: dice.length(1, side), height: dice.length(1, side))
        if dice.chance(50) { layer.setAffineTransform(place(side)) }
        let scale = CGFloat(dice.pick([1, 1, 2, 1.5]))
        guard let flat = LoomLayerRaster.flattened(layer, area: area, scale: scale), let used = LoomLayerCanvas.scale(scale, fitting: area.size), let grid = LoomPixelGrid(flat.image) else { return }
        let device = LoomTransform(scaleX: used, y: used), canvas = LoomLayerCanvas(covering: LoomLayerRaster.box(area, device))!
        let transform = LoomLayerRaster.placement(layer).concatenating(device)
        guard isDrawable(CGRect(x: 0, y: 0, width: 99, height: 99), transform) else { return }
        var log = LayerLog()
        if isGradient, let look = Optional(gradientLayer.look), look.size.width > 0, look.size.height > 0 {
            let bounds = CGRect(origin: .zero, size: look.size)
            log.add(8, look.type == .axial ? 0 : look.type == .radial ? 1 : 2, Double(look.size.width), Double(look.size.height), Double(look.start.x), Double(look.start.y), Double(look.end.x), Double(look.end.y), Double(look.colors.count))
            for color in look.colors {
                let parts = LoomLayerRaster.channels(color)
                log.add(Double(parts.blue), Double(parts.green), Double(parts.red), Double(parts.alpha))
            }
            log.add(Double(look.locations?.count ?? 0))
            for place in look.locations ?? [] { log.add(place) }
            log.add(canvas.covered(LoomLayerRaster.box(bounds, transform)))
            log.add(transform.inverted())
            log.add(round: bounds, layer.cornerRadius, layer.maskedCorners, transform)
        } else if !isGradient, let look = shapeLayer.look {
            log.add(9, look.rule == .evenOdd ? 1 : 0, look.fill == nil ? 0 : 1, look.stroke == nil ? 0 : 1, Double(look.strokeStart), Double(look.strokeEnd))
            log.add(look.fill)
            log.add(look.stroke)
            log.add(look)
            log.add(transform)
            log.add(Double(LoomLayerRaster.pixelsPerUnit(transform)))
            log.add(look.path)
        }
        write(5, [canvas.left, canvas.top, canvas.width, canvas.height], log, grid.pixels)
    }

    private mutating func picture(on raster: LoomContextInkRaster, _ side: Double, _ log: inout LayerLog) {
        let picture = image(), transform = raster.state.transform
        var frame = rect(side).standardized
        if dice.chance(60) { frame.size = CGSize(width: CGFloat(picture.width) / abs(transform.a), height: CGFloat(picture.height) / abs(transform.d)) }
        guard isDrawable(frame, transform), LoomLayerRaster.pixelsPerUnit(transform.inverted()).isFinite else { return }
        raster.draw(picture, in: frame)
        log.add(picture, in: frame, transform)
    }

    mutating func ink() {
        let width = dice.pick([2, 16, 40, 57]), height = dice.pick([1, 17, 38]), side = Double(max(width, height)), scale = CGFloat(dice.pick([1, 1, 2, 1.5]))
        let left = dice.pick([0, 0, -7, 12]), top = dice.pick([0, 0, -9, 5]), frame = CGRect(x: left, y: top, width: width, height: height)
        let region = dice.chance(70) ? frame : frame.insetBy(dx: 1, dy: 0)
        let raster = LoomContextInkRaster(canvas: LoomLayerCanvas(covering: frame)!, region: region, scale: scale, texts: LoomContextTexts())
        var log = LayerLog()
        log.add(edges: region)
        for _ in 0 ... dice.next(9) {
            switch dice.next(15) {
            case 0:
                log.add(10)
                raster.save()
            case 1:
                log.add(11)
                raster.restore()
            case 2, 3:
                let before = raster.state.transform
                raster.concatenate(place(side))
                if !isDrawable(CGRect(x: 0, y: 0, width: 99, height: 99), raster.state.transform) { raster.state.transform = before }
            case 4:
                let rect = rect(side), mask = image(), transform = raster.state.transform
                guard isDrawable(rect.standardized, transform) else { continue }
                log.add(14)
                log.add(edges: LoomLayerRaster.box(rect, transform))
                log.add(edges: rect)
                log.add(transform.inverted())
                log.add(round: rect, 0, .all, transform)
                log.add(mask)
                raster.clip(to: rect, mask: mask)
            case 12, 13, 14: picture(on: raster, side, &log)
            case let kind:
                let transform = raster.state.transform, isUpright = transform.b == 0 && transform.c == 0, rect = rect(side), path = shapePath(side)
                guard holds(rect) else { continue }
                let shape: LoomContextCanvas.Shape = dice.pick([.rect(rect), .ellipse(rect), .path(path)])
                var drawn = LoomShapePath()
                switch shape {
                case let .rect(rect): drawn.add(rect: rect.standardized)
                case let .ellipse(rect): drawn.add(ellipseIn: rect.standardized)
                default: drawn = path
                }
                let isStroke = kind > 9
                if isStroke {
                    raster.state.stroke = color() ?? .black
                    raster.state.cap = dice.pick([.butt, .round, .square])
                    raster.state.join = dice.pick([.miter, .round, .bevel])
                    raster.state.dash = dice.chance(50) ? [] : (0 ... dice.next(3)).map { _ in CGFloat(dice.length(0, 9)) }
                    let width = CGFloat(dice.pick([0, 0.5, 1, 4])), state = raster.state
                    log.add(13, Double(state.cap.rawValue), Double(state.join.rawValue), Double(width), 10)
                    log.add(state.stroke)
                    log.add(Double(state.dash.count))
                    for length in state.dash { log.add(Double(length)) }
                    raster.stroke(shape, width: width)
                } else {
                    let isClip = kind < 7
                    raster.state.fill = color() ?? .black
                    log.add(12, isClip ? 1 : 0)
                    log.add(raster.state.fill)
                    if case let .rect(rect) = shape, isUpright {
                        log.add(1)
                        log.add(edges: LoomLayerRaster.box(rect.standardized, transform))
                    } else {
                        log.add(0)
                    }
                    if isClip { raster.clip(to: shape) } else { raster.fill(shape) }
                }
                log.add(transform)
                log.add(Double(LoomLayerRaster.pixelsPerUnit(transform)))
                log.add(drawn)
            }
        }
        write(6, [left, top, width, height], log, bytes(raster.canvas))
    }
}
