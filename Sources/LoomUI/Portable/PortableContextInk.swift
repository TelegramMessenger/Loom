#if LOOM_PORTABLE && !canImport(CoreText)
import Foundation
import LoomCore
import LoomGeometry

public struct LoomInkScene {
    public let root: Element
    public let frame: CGRect
    public let theme: LoomTheme
    public let labels: [String: LoomCoreTextBackend.Label]
}

public protocol LoomInkBackend: LoomPictureBackend {
    func image(of scene: LoomInkScene, width: Int, height: Int, space: LoomColorSpace?, over previous: LoomPixelImage?) -> LoomPixelImage?
    func draw(_ scene: LoomInkScene, in context: LoomDrawingContext, dirtyRect: CGRect) -> Bool
}

public final class LoomContextInk {
    private final class Measurer: TextMeasurer {
        var theme = LoomTheme.light

        func measureText(_ element: Element, maxWidth: CGFloat) -> CGSize { shaped(element, maxWidth: maxWidth)?.size ?? .zero }

        func imageSize(_ element: Element) -> CGSize {
            let style = element.style
            if style.width == nil, style.height == nil, !style.image.isEmpty, let image = theme.contextImages?[style.image] ?? theme.images?(style.image) {
                return image.pointSize(scale: theme.resolvedImageScale(fallback: 2))
            }
            let side = theme.font(element.effectiveFont).pointSize + 4
            let width = style.width.flatMap { $0.isFinite ? $0 : nil }, height = style.height.flatMap { $0.isFinite ? $0 : nil }
            return CGSize(width: width ?? height ?? side, height: height ?? width ?? side)
        }

        func firstBaseline(_ element: Element) -> CGFloat? {
            element.kind == .text ? LoomTextBaseline.first(theme.font(element.effectiveFont)) : nil
        }

        func textBrokeLines(_ element: Element) -> Bool? { shaped(element, maxWidth: element.frame.width).map { $0.lines.count > 1 } }

        private func shaped(_ element: Element, maxWidth: CGFloat) -> LoomStackedLines? {
            let style = element.style
            let font = theme.font(element.effectiveFont)
            let text: String
            if !style.spans.isNull {
                text = LoomSpans.parse(style.spans).string
            } else if style.markdown == LoomRichMarkdown.mode {
                text = LoomRichMarkdown.parse(style.text).string
            } else {
                text = style.markdown.isEmpty ? style.text : LoomMarkdown.parse(style.text, bold: style.markdown != LoomMarkdown.linksOnly).string
            }
            let label = LoomCoreTextBackend.Label(text, font: font, kern: style.kerning != 0 ? style.kerning : nil)
            return label.stacked(width: min(maxWidth, .greatestFiniteMagnitude), lineLimit: style.lineLimit > 0 ? style.lineLimit : nil, mode: style.lineLimit == 1 ? .singleLine : .standard)
        }
    }

    private let runtime: LoomRuntime
    private let measurer = Measurer()
    private lazy var layout = LayoutEngine(measurer: measurer)
    private var labels: [String: LoomCoreTextBackend.Label] = [:]

    public convenience init(document: Document) { self.init(document: document, trust: .app) }

    public init(document: Document, trust: LoomTrust) {
        runtime = LoomRuntime(document: document, libraries: .standard, trust: trust)
        layout.fractionalFrames = true
    }

    public func prepare(state: [String: Value], size: CGSize, theme: LoomTheme) { prepare(state: state, size: size, theme: theme, fonts: [:]) }

    public func prepare(state: [String: Value], size: CGSize, theme: LoomTheme, images: [String: LoomPixelImage], labels: [String: LoomCoreTextBackend.Label] = [:]) {
        guard !images.isEmpty else { return prepare(state: state, size: size, theme: theme, fonts: [:], labels: labels) }
        var resolved = theme
        resolved.contextImages = images
        resolved.images = { images[$0] ?? theme.images?($0) }
        prepare(state: state, size: size, theme: resolved, fonts: [:], labels: labels)
    }

    public func prepare(state: [String: Value], size: CGSize, theme: LoomTheme, fonts: [String: LoomFont], labels: [String: LoomCoreTextBackend.Label] = [:]) {
        for (name, value) in state { runtime.set(name, value) }
        _ = runtime.flush()
        var resolved = theme
        if !fonts.isEmpty { resolved.nativeFonts.merge(fonts) { _, override in override } }
        measurer.theme = resolved
        self.labels = labels
        runtime.invalidateAllLayout()
        layout.layout(runtime.root, in: size)
    }

    public typealias Geometry = LoomInkGeometry

    public var size: CGSize { runtime.root.frame.size }
    public func geometry(of id: String) -> Geometry? { Geometry(of: id, in: runtime.root) }

    private var inkBackend: LoomInkBackend? { LoomPictureBackends.current as? LoomInkBackend }

    private var scene: LoomInkScene {
        LoomInkScene(root: runtime.root, frame: CGRect(origin: .zero, size: size), theme: measurer.theme, labels: labels)
    }

    public func attachmentImage() -> LoomImage? { renderedImage(scale: 2).map { LoomImage($0, size: size) } }

    public func renderedImage(scale: CGFloat, colorSpace: LoomColorSpace? = nil, over previous: LoomPixelImage? = nil) -> LoomPixelImage? {
        guard scale > 0, let pixels = LoomRuntimeLimits.bitmap(width: size.width, height: size.height, scale: scale) else { return nil }
        if let previous, previous.width != pixels.width || previous.height != pixels.height { return nil }
        return image(width: pixels.width, height: pixels.height, space: colorSpace, over: previous)
    }

    public func renderedImage(pixelWidth: Int, pixelHeight: Int, space: LoomColorSpace, quality: LoomPictureDrawing.Quality = .automatic, isOpaque: Bool = false) -> LoomPixelImage? {
        guard size.width > 0, size.height > 0, pixelWidth > 0, pixelHeight > 0 else { return nil }
        return image(width: pixelWidth, height: pixelHeight, space: space, over: nil)
    }

    private func image(width: Int, height: Int, space: LoomColorSpace?, over previous: LoomPixelImage?) -> LoomPixelImage? {
        inkBackend?.image(of: scene, width: width, height: height, space: space, over: previous)
    }

    @discardableResult
    public func draw(in context: LoomDrawingContext, dirtyRect: CGRect, flipped: Bool = true) -> Bool {
        inkBackend?.draw(scene, in: context, dirtyRect: dirtyRect) ?? false
    }
}
#endif
