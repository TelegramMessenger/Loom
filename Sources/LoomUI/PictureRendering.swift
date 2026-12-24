import Foundation
import LoomCore
import LoomGeometry

public final class LoomPicture {
    let context: CGContext
    public let isHighQuality: Bool

    public init(_ context: CGContext, isHighQuality: Bool = true) { (self.context, self.isHighQuality) = (context, isHighQuality) }

    public func makeImage() -> LoomPixelImage? { context.makeImage() }
    public func displayImage(target: DisplayColorTarget = .window, content: Bool = false) -> LoomPixelImage? { context.displayImage(target: target, content: content) }
    public func colorAt(_ point: CGPoint) -> LoomColor { context.colorAt(point) }
}

public extension LoomPictureDrawing {
    func render() -> LoomPicture? {
        let format = isOpaque ? CGImageAlphaInfo.noneSkipFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue : LoomBitmap.bgra
        guard let context = CGContext(data: nil, width: pixelWidth, height: pixelHeight, bitsPerComponent: 8, bytesPerRow: LoomBitmap.rowBytes(pixelWidth),
                                      space: space ?? deviceColorSpace, bitmapInfo: format) else { return nil }
        context.scaleBy(x: scale, y: scale)
        draw(in: context)
        return LoomPicture(context, isHighQuality: isHighQuality)
    }

    internal func draw(in context: CGContext) {
        var mask: Mask?
        for step in steps {
            if step.mask != mask {
                if mask != nil { context.restoreGState() }
                mask = step.mask
                if let mask {
                    context.saveGState()
                    context.interpolationQuality = mask.quality.native
                    context.concatenate(mask.transform)
                    context.clip(to: mask.rect, mask: mask.image)
                    context.concatenate(mask.transform.inverted())
                }
            }
            step.draw(in: context)
        }
        if mask != nil { context.restoreGState() }
    }

    func image() -> LoomPixelImage? { render()?.makeImage() }

    func image(adjusting pixels: (_ pixels: inout [UInt8], _ width: Int, _ height: Int, _ bytesPerRow: Int) -> Void) -> LoomPixelImage? {
        guard let image = image(), let space = image.colorSpace, let data = image.dataProvider?.data else { return nil }
        var bytes = [UInt8](data as Data)
        pixels(&bytes, image.width, image.height, image.bytesPerRow)
        return LoomBitmap.image(bytes, width: image.width, height: image.height, bytesPerRow: image.bytesPerRow, space: space)
    }
}

extension LoomPictureDrawing.Quality {
    var native: CGInterpolationQuality {
        switch self {
        case .automatic: return .default
        case .none: return .none
        case .low: return .low
        case .medium: return .medium
        case .high: return .high
        }
    }
}

private extension LoomPictureDrawing.Blend {
    var native: CGBlendMode {
        switch self {
        case .normal: return .normal
        case .copy: return .copy
        case .softLight: return .softLight
        case .sourceIn: return .sourceIn
        case .destinationIn: return .destinationIn
        }
    }
}

private extension LoomPictureDrawing.Step {
    func draw(in context: CGContext) {
        let nested = !transform.isIdentity || blend == .destinationIn
        if nested {
            context.saveGState()
            context.concatenate(transform)
        }
        context.setBlendMode(blend.native)
        context.setAlpha(opacity)
        switch content {
        case let .clear(rect):
            context.clear(rect)
        case let .fill(color, rect):
            context.setFillColor(color ?? CGColor(gray: 0, alpha: 1))
            context.fill(rect)
        case let .ellipse(color, rect):
            context.setFillColor(color ?? CGColor(gray: 0, alpha: 1))
            context.fillEllipse(in: rect)
        case let .image(image, rect, quality):
            if blend == .destinationIn { context.clip(to: rect) }
            context.interpolationQuality = quality.native
            context.draw(image, in: rect)
        case let .gradient(colors, start, end):
            guard let gradient = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: colors as CFArray, locations: nil) else { break }
            context.drawLinearGradient(gradient, start: start, end: end, options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
        }
        if nested { context.restoreGState() }
    }
}
