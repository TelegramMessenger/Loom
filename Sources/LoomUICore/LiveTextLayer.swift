#if canImport(CoreText) || os(Windows)
import Foundation
import LoomCore
import LoomGeometry

package final class LiveTextLayer: LoomCALayer {
    package struct Key: Equatable {
        package let box: UInt64
        package let ink: Int
        package let color: LoomCGColor
        package let size: CGSize
        package let scale: CGFloat
        package let offset: CGPoint
        package let space: LoomCGColorSpace

        package init(box: UInt64, ink: Int, color: LoomCGColor, size: CGSize, scale: CGFloat, offset: CGPoint, space: LoomCGColorSpace) {
            self.box = box
            self.ink = ink
            self.color = color
            self.size = size
            self.scale = scale
            self.offset = offset
            self.space = space
        }

        package static func == (l: Key, r: Key) -> Bool {
            l.box == r.box && l.ink == r.ink && l.size == r.size && l.scale == r.scale && l.offset == r.offset
                && (l.color === r.color || l.color == r.color) && (l.space === r.space || l.space == r.space)
        }
    }

    package var key: Key?
    package var boundsSize: CGSize = .zero
    package var inset = Insets()
    package var align: Align = .start
    package var version = 0
    package weak var box: TextBox?
    package var color: LoomCGColor = LoomTheme.rgb(0)
    package var offset: CGPoint = .zero

    package override init() {
        super.init()
        anchorPoint = .zero
    }

#if canImport(QuartzCore)
    package override init(layer: Any) {
        super.init(layer: layer)
    }

    package required init?(coder: NSCoder) { fatalError() }
#else
    package required init(layer: Any) {
        super.init(layer: layer)
    }
#endif

    package override func action(forKey event: String) -> LoomCAAction? { NSNull() }

    package func clear() {
        key = nil
        box = nil
        version &+= 1
        contents = nil
        if isHidden { isHidden = false }
    }

    package override func draw(in ctx: LoomCGContext) {
        guard let box = box else { return }
        if !contentsAreFlipped() {
            ctx.translateBy(x: 0, y: bounds.height)
            ctx.scaleBy(x: 1, y: -1)
        }
        ctx.translateBy(x: offset.x, y: offset.y)
        LoomTextPlacement.draw(box, in: ctx, bounds: CGRect(origin: .zero, size: box.size), color: color, inset: Insets(), align: .start, backingScale: contentsScale)
    }
}
#endif
