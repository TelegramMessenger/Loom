#if LOOM_PORTABLE
import CLoomBridge
import Foundation
import LoomCore
import LoomGeometry

public protocol LoomContextPictureBackend: LoomPictureBackend {
    func image(of text: LoomHostTextLayout, in frame: CGRect, scale: CGFloat) -> LoomPixelImage?
    func image(of ink: LoomInkScene, region: CGRect, scale: CGFloat) -> LoomPixelImage?
}

final class LoomContextTexts {
    private struct Key: Hashable {
        let label: LoomCoreTextBackend.Label
        let width: CGFloat
        let scale: CGFloat
    }

    typealias Picture = (image: LoomPixelImage, frame: CGRect)

    private static let margin: CGFloat = 2
    private static let kept = 512

    private var pictures: [Key: Picture] = [:]

    func picture(of label: LoomCoreTextBackend.Label, width: CGFloat, scale: CGFloat) -> Picture? {
        let key = Key(label: label, width: width, scale: scale)
        if let known = pictures[key] { return known }
        guard let picture = label.layout(width: width).flatMap({ Self.picture(of: $0, scale: scale) }) else { return nil }
        if pictures.count >= Self.kept { pictures = [:] }
        pictures[key] = picture
        return picture
    }

    static func picture(of layout: LoomHostTextLayout, scale: CGFloat) -> Picture? {
        guard let backend = LoomPictureBackends.current as? LoomContextPictureBackend, layout.size.width > 0 else { return nil }
        let margin = Self.margin
        let columns = ((layout.size.width + margin * 2) * scale).rounded(.up)
        let rows = ((layout.size.height + margin * 2) * scale).rounded(.up)
        let frame = CGRect(x: -margin, y: -margin, width: columns / scale, height: rows / scale)
        return backend.image(of: layout, in: frame, scale: scale).map { ($0, frame) }
    }
}

final class LoomContextInkRaster {
    struct State {
        var transform: LoomTransform
        var fill = LoomColor.black
        var stroke = LoomColor.black
        var width: CGFloat = 1
        var cap = LoomStrokeCap.butt
        var join = LoomStrokeJoin.miter
        var dash: [CGFloat] = []
    }

    private(set) var canvas: LoomLayerCanvas
    var state: State
    private var saved: [State] = []
    private let texts: LoomContextTexts

    init(canvas: LoomLayerCanvas, region: CGRect, scale: CGFloat, texts: LoomContextTexts) {
        self.canvas = canvas
        self.texts = texts
        state = State(transform: LoomTransform(scaleX: scale, y: scale))
        if region != canvas.frame { change(LOOM_INK_CLIP, region.intersection(canvas.frame)) }
    }

    private func change(_ operation: Int, _ frame: CGRect = .zero) {
        canvas.edit { loom_picture_layer_ink_state($0, UInt32(operation), LoomPictureRect(frame), LoomPicturePixel(LoomLayerRaster.premultiplied(state.fill))) }
    }

    func save() {
        saved.append(state)
        change(LOOM_INK_SAVE)
    }

    func restore() {
        guard let last = saved.popLast() else { return }
        state = last
        change(LOOM_INK_RESTORE)
    }

    func concatenate(_ transform: LoomTransform) { state.transform = transform.concatenating(state.transform) }

    private var unit: CGFloat { LoomLayerRaster.pixelsPerUnit(state.transform) }

    private var isUpright: Bool { state.transform.b == 0 && state.transform.c == 0 }

    private func device(_ point: CGPoint) -> CGPoint { LoomLayerRaster.apply(state.transform, point) }

    private func path(_ shape: LoomContextCanvas.Shape) -> LoomShapePath {
        var path = LoomShapePath()
        switch shape {
        case let .rect(rect): path.add(rect: rect.standardized)
        case let .ellipse(rect): path.add(ellipseIn: rect.standardized)
        case let .path(given): path = given
        case let .native(never): switch never {}
        }
        return path
    }

    private func draw(_ shape: LoomContextCanvas.Shape, _ operation: Int, width: CGFloat = 0) {
        if operation != LOOM_INK_STROKE, case let .rect(rect) = shape, isUpright {
            change(operation, LoomLayerRaster.box(rect.standardized, state.transform))
            return
        }
        let style = LoomPicturePathStyle(fill: LoomPicturePixel(LoomLayerRaster.premultiplied(state.fill)),
                                         stroke: LoomPicturePixel(LoomLayerRaster.premultiplied(state.stroke)),
                                         width: Double(width), miter: 10, start: 0, end: 1, cap: UInt32(state.cap.rawValue),
                                         join: UInt32(state.join.rawValue), even_odd: false)
        let elements = path(shape).layerElements, dash = state.dash.map { Double($0) }
        canvas.edit { loom_picture_layer_ink_path($0, UInt32(operation), LoomPictureTransform(state.transform), style,
                                                         elements, elements.count, dash, dash.count) }
    }

    func fill(_ shape: LoomContextCanvas.Shape) { draw(shape, LOOM_INK_FILL) }

    func stroke(_ shape: LoomContextCanvas.Shape, width: CGFloat) { draw(shape, LOOM_INK_STROKE, width: width) }

    func clip(to shape: LoomContextCanvas.Shape) { draw(shape, LOOM_INK_CLIP) }

    func clip(to rect: CGRect, mask: LoomPixelImage) {
        draw(mask, rect, LoomLayerRaster.box(rect, state.transform), LOOM_INK_MASK)
    }

    private func draw(_ picture: LoomPixelImage, _ frame: CGRect, _ bounds: CGRect, _ operation: Int) {
        canvas.draw(picture) { id, rows, pixels in
            loom_picture_layer_ink_image(id, rows, pixels, pixels.count, UInt32(operation), LoomPictureRect(bounds), LoomPictureRect(frame),
                                        LoomPictureTransform(state.transform.inverted()), Double(unit))
        }
    }

    private func composite(_ image: LoomPixelImage, in frame: CGRect) {
        let box = LoomLayerRaster.box(frame, state.transform), size = CGSize(width: image.width, height: image.height)
        let whole = CGRect(origin: CGPoint(x: box.minX.rounded(), y: box.minY.rounded()), size: size)
        let isAligned = isUpright && state.transform.a > 0 && state.transform.d > 0 && [box.minX - whole.minX, box.minY - whole.minY, box.width - size.width, box.height - size.height].allSatisfy { abs($0) < 0.001 }
        draw(image, frame, isAligned ? whole : box, isAligned ? LOOM_INK_COMPOSITE : LOOM_INK_IMAGE)
    }

    func draw(_ text: LoomContextText, dirtyRect: CGRect) {
        switch text.storage {
        case let .point(label, point):
            show(label, at: point, width: .greatestFiniteMagnitude, dirtyRect: dirtyRect)
        case let .rect(label, rect):
            save()
            clip(to: .rect(rect))
            show(label, at: rect.origin, width: rect.width, dirtyRect: dirtyRect)
            restore()
        case let .native(.lines(layout, pictures, point)):
            guard unit > 0 else { return }
            if let layout, CGRect(origin: point, size: layout.size).insetBy(dx: -2, dy: -2).intersects(dirtyRect), let picture = LoomContextTexts.picture(of: layout, scale: unit) {
                show(picture, at: point, dirtyRect: dirtyRect)
            }
            for picture in pictures { show(picture, at: point, dirtyRect: dirtyRect) }
        }
    }

    private func show(_ label: LoomCoreTextBackend.Label, at point: CGPoint, width: CGFloat, dirtyRect: CGRect) {
        guard unit > 0, label.length > 0, let picture = texts.picture(of: label, width: width, scale: unit) else { return }
        show(picture, at: point, dirtyRect: dirtyRect)
    }

    private func show(_ picture: LoomContextTexts.Picture, at point: CGPoint, dirtyRect: CGRect) {
        var frame = picture.frame.offsetBy(dx: point.x, dy: point.y)
        guard frame.intersects(dirtyRect) else { return }
        if isUpright, state.transform.a > 0, state.transform.d > 0 {
            let corner = device(frame.origin)
            let snapped = CGPoint(x: corner.x.rounded(), y: corner.y.rounded())
            frame.origin = LoomLayerRaster.apply(state.transform.inverted(), snapped)
        }
        composite(picture.image, in: frame)
    }

    func draw(_ ink: LoomContextInk, dirtyRect: CGRect) {
        let bounds = canvas.layer.use(loom_picture_layer_ink_bounds)
        let box = CGRect(x: bounds.x, y: bounds.y, width: bounds.width, height: bounds.height)
        guard unit > 0, let picture = ink.picture(in: dirtyRect.intersection(LoomLayerRaster.box(box, state.transform.inverted())), scale: unit) else { return }
        composite(picture.image, in: picture.frame)
    }
}
#endif
