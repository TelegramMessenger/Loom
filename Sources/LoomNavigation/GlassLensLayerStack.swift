import Foundation
import LoomCoreAnimation
import LoomGeometry
import QuartzCore

public final class LoomGlassLensLayerStack {
    public static let renderOutset = LoomGlassLensFilterConfiguration.renderOutset

    public let backdrop: CALayer
    public let surface = CALayer()
    public let unlensedContent = CALayer()
    private let background: CALayer
    public let content = CALayer()
    private let foreground: CALayer
    private let highlight: CALayer
    private let contentMask = CAShapeLayer()
    private let backdropField: CALayer
    private let backgroundField: CALayer
    private let contentField: CALayer
    private let foregroundField: CALayer

    public init?(
        makeLayer: (String) -> CALayer,
        makeEffect: (String) -> NSObject,
        makeFilter: (String, Set<String>) -> NSObject?,
        hasSetter: (NSObject, String) -> Bool,
        highlightMatrix: () -> NSValue,
        white: CGColor,
        clear: CGColor,
        black: CGColor
    ) {
        guard let backgroundFilter = makeFilter("glassBackground", LoomGlassLensFilterConfiguration.requiredBackgroundInputs),
              let foregroundFilter = makeFilter("glassForeground", LoomGlassLensFilterConfiguration.foregroundInputs),
              let highlightFilter = makeFilter("vibrantColorMatrix", ["inputColorMatrix", "inputClamp"]),
              let backdropDisplacement = makeFilter("displacementMap", ["inputAmount", "inputSourceSublayerName"]),
              let contentDisplacement = makeFilter("displacementMap", ["inputAmount", "inputSourceSublayerName"]) else {
            return nil
        }
        backdrop = makeLayer("CABackdropLayer")
        background = makeLayer("CABackdropLayer")
        foreground = makeLayer("CABackdropLayer")
        let backdropEffect = makeEffect("CASDFGlassDisplacementEffect")
        let contentEffect = makeEffect("CASDFGlassDisplacementEffect")
        for effect in [backdropEffect, contentEffect] {
            effect.setValue(1.0, forKey: "curvature")
            effect.setValue(0.0, forKey: "angle")
            effect.setValue(0.0, forKey: "maskOffset")
        }
        func shape(effect: NSObject, name: String) -> CALayer {
            let field = makeLayer("CASDFLayer")
            field.name = name
            field.frame = .zero
            field.setValue(effect, forKey: "effect")
            field.setValue(0.0, forKey: "smoothness")
            let element = makeLayer("CASDFElementLayer")
            element.frame = field.bounds
            element.cornerRadius = 0
            element.setValue("bounds", forKey: "mode")
            element.setValue("union", forKey: "operation")
            field.addSublayer(element)
            return field
        }
        backdropField = shape(effect: backdropEffect, name: "lensBackdropField")
        contentField = shape(effect: contentEffect, name: "lensContentField")
        func output() -> NSObject {
            let effect = makeEffect("CASDFOutputEffect")
            effect.setValue(-10000.0, forKey: "minimum")
            effect.setValue(Self.renderOutset, forKey: "maximum")
            return effect
        }
        backgroundField = shape(effect: output(), name: "lensBackgroundField")
        foregroundField = shape(effect: output(), name: "lensForegroundField")
        let highlightEffect = makeEffect("CASDFKeyFillHighlightEffect")
        highlightEffect.setValue(white, forKey: "keyColor")
        highlightEffect.setValue(white, forKey: "fillColor")
        for (key, value) in LoomGlassLensFilterConfiguration.highlightDefaults {
            if hasSetter(highlightEffect, key) { highlightEffect.setValue(value, forKey: key) }
        }
        highlight = shape(effect: highlightEffect, name: "lensHighlight")
        highlightFilter.setValue(highlightMatrix(), forKey: "inputColorMatrix")
        highlightFilter.setValue(1.0, forKey: "inputClamp")
        highlight.filters = [highlightFilter]
        for (filter, name, field) in [
            (backgroundFilter, "lensBackground", backgroundField),
            (foregroundFilter, "lensForeground", foregroundField),
            (backdropDisplacement, "lensBackdrop", backdropField),
            (contentDisplacement, "lensContent", contentField),
        ] {
            filter.setValue(name, forKey: "name")
            filter.setValue(field.name!, forKey: "inputSourceSublayerName")
        }
        let backgroundKeys = Set(backgroundFilter.value(forKey: "inputKeys") as? [String] ?? [])
        func setBackground(_ value: Any, forKey key: String) {
            if backgroundKeys.contains(key) { backgroundFilter.setValue(value, forKey: key) }
        }
        for key in LoomGlassLensFilterConfiguration.backgroundZeroInputs {
            setBackground(0.0, forKey: key)
        }
        for key in LoomGlassLensFilterConfiguration.backgroundUnitInputs {
            setBackground(1.0, forKey: key)
        }
        setBackground(clear, forKey: "inputFaceColorMatrixFillColor")
        setBackground(black, forKey: "inputShadowColorMatrixFillColor")
        setBackground(NSValue(size: CGSize(width: 0, height: 7)), forKey: "inputShadowOffset")
        for (key, value) in LoomGlassLensFilterConfiguration.backgroundDefaults {
            setBackground(value, forKey: key)
        }
        for (key, value) in LoomGlassLensFilterConfiguration.foregroundDefaults {
            foregroundFilter.setValue(value, forKey: key)
        }
        backdropDisplacement.setValue(0.0, forKey: "inputAmount")
        contentDisplacement.setValue(0.0, forKey: "inputAmount")
        backdrop.filters = [backdropDisplacement]
        background.filters = [backgroundFilter]
        content.filters = [contentDisplacement]
        foreground.filters = [foregroundFilter]
        backdrop.addSublayer(backdropField)
        background.addSublayer(backgroundField)
        content.addSublayer(contentField)
        foreground.addSublayer(foregroundField)
        contentField.zPosition = -1
        unlensedContent.name = "lensUnlensedContent"
        for layer in [surface, content, contentMask, unlensedContent] {
            layer.anchorPoint = .zero
            layer.masksToBounds = false
        }
        content.mask = contentMask
        contentMask.fillColor = black
        for layer in [background, content, foreground, highlight] { surface.addSublayer(layer) }
    }

    public func update(frame: CGRect, progress: CGFloat, canvasSize: CGSize, scale: CGFloat, animation: LoomGlassLensAnimation) {
        let layout = LoomGlassLensLayout(frame: LoomRect(frame), progress: progress, canvasSize: LoomSize(canvasSize),
                                         scale: scale, renderOutset: Self.renderOutset)
        let bounds = layout.contentBounds.cgRect
        let fieldBounds = layout.fieldBounds.cgRect
        unlensedContent.frame = layout.unlensedContentFrame.cgRect
        animation.frame(backdrop, layout.backdropFrame.cgRect, boundsOrigin: fieldBounds.origin)
        animation.frame(surface, layout.surfaceFrame.cgRect)
        for layer in [backdrop, background, foreground, highlight] {
            animation.update(layer, key: "opacity", value: layout.opacity)
        }
        for layer in [content, contentMask] {
            animation.frame(layer, bounds)
            layer.contentsScale = layout.scale
        }
        for layer in [background, foreground] {
            animation.frame(layer, fieldBounds, boundsOrigin: fieldBounds.origin)
            layer.contentsScale = layout.scale
        }
        for field in [backdropField, backgroundField, contentField, foregroundField, highlight] {
            animation.frame(field, fieldBounds, boundsOrigin: fieldBounds.origin)
            field.contentsScale = layout.scale
            if let shape = field.sublayers?.first {
                animation.frame(shape, bounds)
                animation.update(shape, key: "cornerRadius", value: layout.cornerRadius)
                shape.contentsScale = layout.scale
            }
        }
        for layer in [backdrop, background, foreground] { layer.setValue(layout.scale, forKey: "scale") }
        animation.update(contentMask, key: "path", value: CGPath(roundedRect: bounds, cornerWidth: layout.cornerRadius,
                                                               cornerHeight: layout.cornerRadius, transform: nil))
        animation.update(backdrop, key: "filters.lensBackdrop.inputAmount", value: layout.backdropDisplacement)
        animation.update(backdropField, key: "effect.height", value: layout.backdropEffectHeight)
        animation.update(background, key: "filters.lensBackground.inputInnerRefractionAmount", value: layout.innerRefractionAmount)
        animation.update(background, key: "filters.lensBackground.inputInnerRefractionHeight", value: layout.innerRefractionHeight)
        animation.update(background, key: "filters.lensBackground.inputShadowAmount", value: layout.shadowAmount)
        animation.update(content, key: "filters.lensContent.inputAmount", value: layout.contentDisplacement)
        animation.update(contentField, key: "effect.height", value: layout.contentEffectHeight)
        animation.update(foreground, key: "filters.lensForeground.inputAberrationAmount", value: layout.aberrationAmount)
        animation.update(foreground, key: "filters.lensForeground.inputAberrationOffset", value: layout.aberrationOffset)
        animation.update(foreground, key: "filters.lensForeground.inputEdgeStart", value: layout.edgeStart)
    }
}

public enum LoomGlassLensAnimation {
    case immediate
    case animated(duration: TimeInterval, timingFunction: CAMediaTimingFunctionName)
    case spring(duration: TimeInterval)

    public var duration: TimeInterval {
        switch self {
        case .immediate:
            return 0
        case let .animated(duration, _), let .spring(duration):
            return max(0, duration)
        }
    }

    public func update(_ layer: CALayer, key: String, value: Any) {
        if let current = layer.value(forKeyPath: key) as? NSObject, let next = value as? NSObject, current.isEqual(next) {
            if case .immediate = self {
                layer.removeAnimation(forKey: key)
            }
            return
        }
        let existing = layer.animation(forKey: key) as? CABasicAnimation
        let previous = existing.map { layer.presentation()?.value(forKeyPath: key) ?? $0.fromValue } ?? layer.value(forKeyPath: key)
        layer.setValue(value, forKeyPath: key)
        layer.removeAnimation(forKey: key)
        guard duration > 0, let previous else {
            return
        }
        let animation: CABasicAnimation
        switch self {
        case .immediate:
            return
        case let .animated(duration, timingFunction):
            animation = CABasicAnimation(keyPath: key)
            animation.duration = duration
            animation.timingFunction = CAMediaTimingFunction(name: timingFunction)
        case let .spring(duration):
            animation = CASpringAnimation.navigation(keyPath: key, duration: duration)
        }
        animation.fromValue = previous
        animation.toValue = value
        layer.add(animation, forKey: key)
    }

    public func frame(_ layer: CALayer, _ frame: CGRect, boundsOrigin: CGPoint = .zero) {
        update(layer, key: "position", value: NSValue(point: frame.origin))
        update(layer, key: "bounds", value: NSValue(rect: CGRect(origin: boundsOrigin, size: frame.size)))
    }
}
