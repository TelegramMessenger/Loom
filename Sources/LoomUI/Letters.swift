import LoomPlatform
#if canImport(CoreText)
import CoreText
#endif
import LoomCore
import LoomGeometry

public final class LoomLetters {
    public let frames: [CGRect]
    public var count: Int { frames.count }
    public var isActive: Bool { !ended }

    let container: LoomCALayer
    let layers: [LoomCALayer]
    weak var host: TextLayer?
    var ended = false

    private let box: UInt64
    private let color: LoomCGColor
    private let size: CGSize
    private let scale: CGFloat
    private let inset: Insets
    private let align: Align

    #if DEBUG
    static var live = 0
    #endif

    public func setTransform(_ i: Int, _ t: CATransform3D) {
        layers[i].transform = t
    }

    public func end() {
        if let h = host, h.letters === self {
            h.endLetters()
        } else {
            finish()
        }
    }

    func finish() {
        guard !ended else { return }
        ended = true
        host = nil
        container.removeFromSuperlayer()
    }

    func matches(_ box: TextBox, _ color: LoomCGColor, _ size: CGSize, _ scale: CGFloat, _ inset: Insets, _ align: Align) -> Bool {
        self.box == box.serial && size == self.size && scale == self.scale && inset == self.inset && align == self.align && color == self.color
    }

    deinit {
        #if DEBUG
        LoomLetters.live -= 1
        #endif
    }

    static let maxLetters = 4000

    init?(box: TextBox, color: LoomCGColor, bounds: CGRect, scale rawScale: CGFloat, inset: Insets, align: Align, space: LoomCGColorSpace) {
        let hosted = box.key.host != nil
        let scale = max(1, rawScale)
        guard let atlas = LoomGlyphAtlas.make(box: box, color: color, bounds: bounds, scale: rawScale, inset: inset, align: align, space: space, limit: LoomLetters.maxLetters) else { return nil }
        let at = atlas.at
        let container = LetterLayer()
        container.frame = bounds
        container.contentsScale = scale
        func addFills(_ fills: [(rect: CGRect, color: LoomCGColor)]) {
            for fill in fills {
                let layer = LetterLayer()
                layer.contentsScale = scale
                layer.frame = fill.rect.offsetBy(dx: at.x, dy: at.y)
                layer.backgroundColor = fill.color
                container.addSublayer(layer)
            }
        }
        if hosted { addFills(box.backgroundFills) }
        var frames: [CGRect] = []
        var layers: [LoomCALayer] = []
        frames.reserveCapacity(atlas.glyphs.count)
        layers.reserveCapacity(atlas.glyphs.count)
        for g in atlas.glyphs {
            let l = LetterLayer()
            l.contents = atlas.image
            l.contentsScale = scale
            l.contentsRect = g.cell
            l.frame = g.frame
            container.addSublayer(l)
            frames.append(g.frame)
            layers.append(l)
        }
        if hosted { addFills(box.fills) }
        self.frames = frames
        self.layers = layers
        self.container = container
        self.box = box.serial
        self.color = color
        self.size = bounds.size
        self.scale = rawScale
        self.inset = inset
        self.align = align
        #if DEBUG
        LoomLetters.live += 1
        #endif
    }
}

final class LetterLayer: LoomCALayer {
    override func action(forKey event: String) -> LoomCAAction? { NSNull() }
}

extension LoomView {
    public func beginLetters(_ element: Element) -> LoomLetters? {
        guard let t = element.renderObject as? TextLayer else { return nil }
        return t.beginLetters()
    }

    public func activeLetters(_ element: Element) -> LoomLetters? {
        (element.renderObject as? TextLayer)?.letters
    }
}
