import LoomCore
import QuartzCore

public enum LoomRevealMotion {
    public static let key = "reveal"
    public static let duration: Double = 0.35
    public static let far = LoomTiming.bezier(0.5, 1.0 + 0.4 / 3.0, 1.0, 1.0)
    public static let flashName = "loom.reveal.flash"

    public static func spring(_ keyPath: String) -> CASpringAnimation {
        let a = CASpringAnimation(keyPath: keyPath)
        a.mass = 3
        a.stiffness = 1000
        a.damping = 500
        a.initialVelocity = 0
        a.duration = 0.5
        a.timingFunction = CAMediaTimingFunction(name: .linear)
        return a
    }

    public static func position(near: Bool) -> CABasicAnimation {
        guard near else {
            let a = CABasicAnimation(keyPath: "position")
            a.duration = duration
            a.timingFunction = far.function
            return a
        }
        let a = spring("position")
        a.speed = Float(a.duration / duration)
        return a
    }

    public static func flash(frame: CGRect, color: CGColor?, delay: Double, in host: CALayer) -> CALayer {
        let flash = CALayer()
        flash.actions = ["position": NSNull(), "bounds": NSNull(), "opacity": NSNull(), "backgroundColor": NSNull()]
        flash.frame = frame
        flash.backgroundColor = color
        flash.opacity = 0
        flash.zPosition = 999
        flash.name = flashName
        host.addSublayer(flash)
        let a = spring("opacity")
        a.fromValue = 0
        a.toValue = 0.5
        a.autoreverses = true
        a.isRemovedOnCompletion = true
        a.fillMode = .forwards
        if delay > 0 {
            a.beginTime = flash.convertTime(CACurrentMediaTime(), from: nil) + delay
            a.fillMode = .both
        }
        a.delegate = LoomAnimationCompletion { [weak flash] _ in flash?.removeFromSuperlayer() }
        flash.add(a, forKey: "opacity")
        return flash
    }

    public static func pulse(_ layer: CALayer, since: TimeInterval) {
        let a = spring("opacity")
        a.fromValue = layer.presentation()?.opacity ?? layer.opacity
        a.toValue = 0.5
        a.autoreverses = true
        a.beginTime = layer.convertTime(since, from: nil)
        layer.add(a, forKey: flashName)
    }

    public static func removeFlashes(in layer: CALayer) {
        layer.sublayers?.filter { $0.name == flashName }.forEach { $0.removeFromSuperlayer() }
    }
}

public protocol LoomAnimationObject: AnyObject {}
extension CAAnimation: LoomAnimationObject {}

public protocol LoomSpringAnimationObject: LoomAnimationObject {}
extension CASpringAnimation: LoomSpringAnimationObject {}

public enum LoomLayerPresentationBridge {
    public struct TimingValues: Equatable {
        public let speed: Double
        public let beginTime: Double
        public let timeOffset: Double
        public let duration: Double
        public let autoreverses: Bool
        public let repeatDuration: Double
        public let repeatCount: Double
        public let fillsBackwards: Bool
        public let fillsForwards: Bool
        public let removedOnCompletion: Bool
    }

    public struct ControlPoints: Equatable {
        public let x1: Double
        public let y1: Double
        public let x2: Double
        public let y2: Double
    }

    public enum Payload: Equatable {
        case scalar(Double)
        case point(CGPoint)
        case rect(CGRect)
    }

    public struct SpringParameters: Equatable {
        public let mass: Double
        public let stiffness: Double
        public let damping: Double
        public let velocity: Double
        public let duration: Double
    }

    public enum AnimationNode {
        case group(timing: TimingValues, curve: ControlPoints?, children: [AnimationNode])
        case spring(timing: TimingValues, keyPath: String, additive: Bool, params: SpringParameters, from: Payload?, to: Payload?)
        case basic(timing: TimingValues, keyPath: String, additive: Bool, curve: ControlPoints?, from: Payload?, to: Payload?)
        case keyframe(timing: TimingValues, keyPath: String, additive: Bool, curve: ControlPoints?, values: [Payload?], keyTimes: [Double]?, discrete: Bool, curves: [ControlPoints?])
    }

    public struct Snapshot {
        public let position: CGPoint
        public let bounds: CGRect
        public let anchorPoint: CGPoint
        public let frame: CGRect
        public let localTime: Double
        public let animations: [AnimationNode]
    }

    public static func mediaTime() -> Double {
        CACurrentMediaTime()
    }

    public static func snapshot(of layer: LoomHostLayer, at time: Double) -> Snapshot? {
        guard let caLayer = layer.appKitLayer else { return nil }
        let animations: [AnimationNode]
        if let keys = caLayer.animationKeys(), !keys.isEmpty {
            animations = keys.compactMap { caLayer.animation(forKey: $0).flatMap(node) }
        } else {
            animations = []
        }
        return Snapshot(
            position: caLayer.position,
            bounds: caLayer.bounds,
            anchorPoint: caLayer.anchorPoint,
            frame: caLayer.frame,
            localTime: caLayer.convertTime(time, from: nil),
            animations: animations
        )
    }

    public static func presentedBounds(of layer: LoomHostLayer) -> CGRect? {
        layer.appKitLayer?.presentation()?.bounds
    }

    public static func superlayer(of layer: LoomHostLayer) -> LoomHostLayer? {
        layer.appKitLayer?.superlayer
    }

    public static func isSame(_ a: LoomHostLayer, _ b: LoomHostLayer?) -> Bool {
        guard let la = a.appKitLayer, let lb = b?.appKitLayer else { return false }
        return la === lb
    }

    public static func convert(_ rect: CGRect, from source: LoomHostLayer, to root: LoomHostLayer) -> CGRect {
        guard let fromLayer = source.appKitLayer, let rootLayer = root.appKitLayer else { return rect }
        return rootLayer.convert(rect, from: fromLayer)
    }

    public static func convertVector(_ vector: CGPoint, from source: LoomHostLayer, to root: LoomHostLayer) -> CGPoint {
        guard let fromLayer = source.appKitLayer, let rootLayer = root.appKitLayer else { return vector }
        let a = rootLayer.convert(CGPoint.zero, from: fromLayer)
        let b = rootLayer.convert(vector, from: fromLayer)
        return CGPoint(x: b.x - a.x, y: b.y - a.y)
    }

    public static func inspect(_ animation: LoomAnimationObject) -> AnimationNode? {
        guard let caAnimation = animation as? CAAnimation else { return nil }
        return node(caAnimation)
    }

    public static func springParameters(_ animation: LoomSpringAnimationObject) -> SpringParameters? {
        guard let s = animation as? CASpringAnimation else { return nil }
        return SpringParameters(
            mass: Double(s.mass),
            stiffness: Double(s.stiffness),
            damping: Double(s.damping),
            velocity: Double(s.initialVelocity),
            duration: s.duration
        )
    }

    private static func timingValues(_ a: CAAnimation) -> TimingValues {
        let fill = a.fillMode
        return TimingValues(
            speed: Double(a.speed),
            beginTime: a.beginTime,
            timeOffset: a.timeOffset,
            duration: a.duration,
            autoreverses: a.autoreverses,
            repeatDuration: a.repeatDuration,
            repeatCount: Double(a.repeatCount),
            fillsBackwards: fill == .backwards || fill == .both,
            fillsForwards: fill == .forwards || fill == .both,
            removedOnCompletion: a.isRemovedOnCompletion
        )
    }

    private static func controlPoints(_ function: CAMediaTimingFunction?) -> ControlPoints? {
        guard let function else { return nil }
        var c1: [Float] = [0, 0]
        var c2: [Float] = [0, 0]
        function.getControlPoint(at: 1, values: &c1)
        function.getControlPoint(at: 2, values: &c2)
        return ControlPoints(x1: Double(c1[0]), y1: Double(c1[1]), x2: Double(c2[0]), y2: Double(c2[1]))
    }

    private static func payload(_ value: Any?, for path: String) -> Payload? {
        switch path {
        case "position", "bounds.origin":
            return (value as? NSValue).map { .point($0.pointValue) }
        case "bounds":
            return (value as? NSValue).map { .rect($0.rectValue) }
        case "position.x", "position.y", "bounds.origin.x", "bounds.origin.y", "bounds.size.width", "bounds.size.height":
            return (value as? NSNumber).map { .scalar($0.doubleValue) }
        default:
            return nil
        }
    }

    private static func node(_ a: CAAnimation) -> AnimationNode? {
        let timing = timingValues(a)
        if let group = a as? CAAnimationGroup {
            let children = (group.animations ?? []).compactMap(node)
            return .group(timing: timing, curve: controlPoints(group.timingFunction), children: children)
        }
        guard let property = a as? CAPropertyAnimation, let path = property.keyPath else { return nil }
        if let spring = a as? CASpringAnimation {
            let params = SpringParameters(
                mass: Double(spring.mass),
                stiffness: Double(spring.stiffness),
                damping: Double(spring.damping),
                velocity: Double(spring.initialVelocity),
                duration: spring.duration
            )
            return .spring(
                timing: timing,
                keyPath: path,
                additive: spring.isAdditive,
                params: params,
                from: payload(spring.fromValue, for: path),
                to: payload(spring.toValue, for: path)
            )
        }
        if let basic = a as? CABasicAnimation {
            return .basic(
                timing: timing,
                keyPath: path,
                additive: basic.isAdditive,
                curve: controlPoints(basic.timingFunction),
                from: payload(basic.fromValue, for: path),
                to: payload(basic.toValue, for: path)
            )
        }
        if let keyframes = a as? CAKeyframeAnimation, let rawValues = keyframes.values, !rawValues.isEmpty {
            return .keyframe(
                timing: timing,
                keyPath: path,
                additive: keyframes.isAdditive,
                curve: controlPoints(keyframes.timingFunction),
                values: rawValues.map { payload($0, for: path) },
                keyTimes: keyframes.keyTimes?.map(\.doubleValue),
                discrete: keyframes.calculationMode == .discrete,
                curves: (keyframes.timingFunctions ?? []).map(controlPoints)
            )
        }
        return nil
    }
}

public struct LoomVectorLayerKey: Hashable {
    public let digest: UInt64
    public let width: Int
    public let height: Int
    public let current: UInt32
    public let tint: UInt32

    public init(digest: UInt64, width: Int, height: Int, current: UInt32, tint: UInt32) {
        self.digest = digest
        self.width = width
        self.height = height
        self.current = current
        self.tint = tint
    }
}

public final class LoomVectorLayer: CALayer {
    public var drawnKey: LoomVectorLayerKey?
    public var drawnStrokeStyle = ""
    public var builtLayers = false
    public var strokeLayers: [CAShapeLayer] = []
    public var layerCount = 0

    public override func action(forKey event: String) -> CAAction? { NSNull() }

    public func clear() {
        sublayers?.forEach { $0.removeFromSuperlayer() }
        strokeLayers = []
        layerCount = 0
        builtLayers = false
    }
}

public final class VectorShapeLayer: CAShapeLayer {
    public override func action(forKey event: String) -> CAAction? { NSNull() }
}

public final class VectorPlainLayer: CALayer {
    public override func action(forKey event: String) -> CAAction? { NSNull() }
}

public final class VectorGradientLayer: CAGradientLayer {
    public override func action(forKey event: String) -> CAAction? { NSNull() }
}

public enum LoomVectorLayerTools {
    private static func lineCap(_ name: String) -> CAShapeLayerLineCap {
        switch name {
        case "round": return .round
        case "square": return .square
        default: return .butt
        }
    }

    private static func lineJoin(_ name: String) -> CAShapeLayerLineJoin {
        switch name {
        case "round": return .round
        case "bevel": return .bevel
        default: return .miter
        }
    }

    public static func setEdges(_ layer: CALayer, hard: Bool) {
        let edges: CAEdgeAntialiasingMask = hard ? [] : [.layerLeftEdge, .layerRightEdge, .layerBottomEdge, .layerTopEdge]
        if layer.edgeAntialiasingMask != edges { layer.edgeAntialiasingMask = edges }
    }

    public static func makePlain(bounds: CGRect) -> VectorPlainLayer {
        let layer = VectorPlainLayer()
        layer.frame = bounds
        layer.allowsGroupOpacity = true
        return layer
    }

    public static func makeShape(bounds: CGRect, path: CGPath?, fillColor: CGColor?, evenOdd: Bool) -> VectorShapeLayer {
        let layer = VectorShapeLayer()
        layer.frame = bounds
        layer.path = path
        layer.fillRule = evenOdd ? .evenOdd : .nonZero
        layer.fillColor = fillColor
        return layer
    }

    public static func makeStroke(
        bounds: CGRect,
        path: CGPath,
        width: CGFloat,
        cap: Int,
        join: Int,
        overrideCap: String,
        overrideJoin: String,
        miterLimit: CGFloat,
        dash: [NSNumber]?,
        dashPhase: CGFloat
    ) -> (layer: VectorShapeLayer, isMiterJoin: Bool) {
        let layer = VectorShapeLayer()
        layer.frame = bounds
        layer.path = path
        layer.fillColor = nil
        layer.lineWidth = width
        layer.lineCap = overrideCap.isEmpty ? [CAShapeLayerLineCap.butt, .round, .square][cap] : lineCap(overrideCap)
        layer.lineJoin = overrideJoin.isEmpty ? [CAShapeLayerLineJoin.miter, .round, .bevel][join] : lineJoin(overrideJoin)
        layer.miterLimit = miterLimit
        if let dash {
            layer.lineDashPattern = dash
            layer.lineDashPhase = dashPhase
        }
        return (layer, layer.lineJoin == .miter)
    }

    public static func strokeExtent(path: CGPath, layer: VectorShapeLayer) -> CGRect {
        let cap: CGLineCap = layer.lineCap == .round ? .round : layer.lineCap == .square ? .square : .butt
        let join: CGLineJoin = layer.lineJoin == .round ? .round : layer.lineJoin == .bevel ? .bevel : .miter
        return path.copy(strokingWithWidth: layer.lineWidth, lineCap: cap, lineJoin: join, miterLimit: layer.miterLimit).boundingBoxOfPath
    }

    public static func makeGradient(
        bounds: CGRect,
        transform: CGAffineTransform,
        colors: [CGColor],
        offsets: [Double],
        radial: Bool,
        start: CGPoint,
        end: CGPoint
    ) -> VectorGradientLayer {
        let layer = VectorGradientLayer()
        layer.anchorPoint = .zero
        layer.bounds = bounds
        layer.position = .zero
        layer.setAffineTransform(transform)
        layer.colors = colors
        layer.locations = offsets.map { NSNumber(value: $0) }
        layer.type = radial ? .radial : .axial
        layer.startPoint = start
        layer.endPoint = end
        return layer
    }

    public static func addSublayer(_ child: LoomHostLayer, to parent: LoomHostLayer) {
        guard let c = child.appKitLayer, let p = parent.appKitLayer else { return }
        p.addSublayer(c)
    }

    public static func setMask(_ mask: LoomHostLayer?, on layer: LoomHostLayer) {
        layer.appKitLayer?.mask = mask?.appKitLayer
    }

    public static func setBitmap(_ host: LoomVectorLayer, image: CGImage?, scale: CGFloat) {
        host.contentsScale = scale
        host.contentsGravity = .resize
        host.contents = image
    }

    public static func hasTrimmedStroke(_ host: LoomVectorLayer) -> Bool {
        guard let first = host.strokeLayers.first else { return false }
        return first.strokeStart != 0 || first.strokeEnd != 1
    }

    public static func applyStrokeTrim(on layers: [CAShapeLayer], start: CGFloat, end: CGFloat, curve: LoomCurve?) {
        for layer in layers {
            if let curve {
                let p = layer.presentation() ?? layer
                if p.strokeStart != start { layer.add(curve.animation(keyPath: "strokeStart", from: p.strokeStart), forKey: "strokeStart") }
                if p.strokeEnd != end { layer.add(curve.animation(keyPath: "strokeEnd", from: p.strokeEnd), forKey: "strokeEnd") }
            }
            layer.strokeStart = start
            layer.strokeEnd = end
        }
    }
}
