import AppKit
import LoomCore
import LoomGeometry

typealias LoomPointerControls = LoomPointerTransformControls

final class LoomPointerBinding {
    weak var reference: Element?
    weak var layer: LoomLayer?
    let specification: Value
    let spec: LoomPointerTransformSpec
    private var state = LoomPointerTransformState()
    var rollPending = false
    private let colors: [CGColor]
    private(set) var transform: CATransform3D?
    private(set) var shiftVisible = false

    var pose: SIMD3<Double> { state.pose }
    var roll: Double { state.roll }
    var suspended: Bool { state.suspended }
    var frozen: Bool { state.frozen }
    var shaderArgument: Int? { spec.shaderArgument }
    var referenceId: String? { reference?.style.id }
    var hidesWithoutShift: Bool { spec.hidesWithoutShift }
    var dependsOnSize: Bool { spec.dependsOnSize }
    var hasColors: Bool { !colors.isEmpty }
    var moving: Bool { state.moving }
    var pitchAngle: Double { state.pitchAngle(spec: spec) }
    var yawAngle: Double { state.yawAngle(spec: spec) }
    var argument: SIMD4<Float> { state.argument(spec: spec) }

    init(layer: LoomLayer, reference: Element, specification: Value, colors: [CGColor] = []) {
        self.layer = layer
        self.reference = reference
        self.specification = specification
        self.spec = LoomPointerTransformSpec(value: specification)
        self.colors = colors
    }

    var color: CGColor? {
        guard let index = state.colorIndex(spec: spec, count: colors.count) else { return nil }
        return colors[index]
    }

    func aim(_ point: CGPoint?, in view: LoomView) {
        state.target = .zero
        guard !state.suspended, let point, let reference, !reference.style.hidden, !reference.style.disabled else { return }
        let frame = reference.frame
        let parentPoint: CGPoint
        if let parent = reference.parent {
            guard let local = view.drawnContentPoint(point, in: parent) else { return }
            parentPoint = local
        } else {
            parentPoint = point
        }
        state.aimNormalized(localPoint: parentPoint, frame: frame)
    }

    func reset() {
        state.reset()
        compose()
    }

    func adopt(_ other: LoomPointerBinding) {
        state.adopt(other.state)
    }

    @discardableResult
    func setRoll(_ value: Double) -> Bool {
        state.setRoll(value)
    }

    func apply(_ controls: LoomPointerControls) -> (aims: Bool, rolls: Bool) {
        state.apply(controls)
    }

    func shaderDue(throttled: Bool) -> Bool {
        state.shaderDue(spec: spec, throttled: throttled)
    }

    func step(_ dt: Double) {
        state.step(spec: spec, dt: dt)
        compose()
    }

    func compose(size: CGSize? = nil, backingScale: CGFloat? = nil) {
        let resolvedSize = size ?? layer?.bounds.size ?? .zero
        let resolvedScale = backingScale ?? layer?.contentsScale ?? 2
        let result = state.compose(spec: spec, size: resolvedSize, backingScale: resolvedScale)
        shiftVisible = result.shiftVisible
        transform = result.transform.map(Self.caTransform)
    }

    private static func caTransform(_ t: LoomTransform3D) -> CATransform3D {
        CATransform3D(
            m11: t.m11, m12: t.m12, m13: t.m13, m14: t.m14,
            m21: t.m21, m22: t.m22, m23: t.m23, m24: t.m24,
            m31: t.m31, m32: t.m32, m33: t.m33, m34: t.m34,
            m41: t.m41, m42: t.m42, m43: t.m43, m44: t.m44
        )
    }
}

public struct LoomPointerState: Equatable {
    public var x: Double
    public var y: Double
    public var hover: Double
    public var roll: Double
    public var pitch: Double
    public var yaw: Double

    public init(x: Double = 0, y: Double = 0, hover: Double = 0, roll: Double = 0, pitch: Double = 0, yaw: Double = 0) {
        self.x = x
        self.y = y
        self.hover = hover
        self.roll = roll
        self.pitch = pitch
        self.yaw = yaw
    }
}

final class LoomPointerTransforms {
    weak var view: LoomView?
    private var bindings: [ObjectIdentifier: LoomPointerBinding] = [:]
    private var cancel: (() -> Void)?
    private var observer: NSObjectProtocol?
    private var point: CGPoint?
    private var rolls: [String: Double] = [:]
    private var frozen = false

    init(view: LoomView) {
        self.view = view
        frozen = view.freezesPointerTransforms
        observer = NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.accessibilityDisplayOptionsDidChangeNotification, object: nil, queue: .main) { [weak self] _ in
            if NSWorkspace.shared.accessibilityDisplayShouldReduceMotion { self?.reset() }
        }
    }

    deinit {
        if let observer { NSWorkspace.shared.notificationCenter.removeObserver(observer) }
        cancel?()
    }

    func bind(_ binding: LoomPointerBinding, to layer: LoomLayer) {
        guard let view else { return }
        let reference = binding.referenceId
        let previous = bindings[ObjectIdentifier(layer)]
        if let peer = previous.flatMap({ $0.referenceId == reference ? $0 : nil }) ?? bindings.values.first(where: { reference != nil && $0.referenceId == reference }) {
            binding.adopt(peer)
        }
        bindings[ObjectIdentifier(layer)] = binding
        layer.surfaceIfNeeded().pointer = binding
        if let id = binding.referenceId, let roll = rolls[id] { binding.setRoll(roll) }
        binding.aim(point, in: view)
        binding.compose()
        startIfNeeded()
    }

    func setRoll(_ roll: Double, reference: String) {
        rolls[reference] = roll == 0 ? nil : roll
        var changed: [LoomPointerBinding] = []
        for binding in bindings.values where binding.referenceId == reference {
            if binding.setRoll(roll) { changed.append(binding) }
        }
        guard !changed.isEmpty else { return }
        if cancel != nil {
            for binding in changed { binding.rollPending = true }
            return
        }
        LoomFrameCommit.frame(bracket: true) {
            CATransaction.setDisableActions(true)
            for binding in changed {
                binding.compose()
                apply(binding)
            }
        }
        view?.pointerPosesChanged()
    }

    func update(_ binding: LoomPointerBinding, _ controls: LoomPointerControls) {
        guard let view else { return }
        let changed = binding.apply(controls)
        if changed.aims {
            binding.aim(point, in: view)
            startIfNeeded()
        }
        guard changed.rolls else { return }
        if cancel != nil {
            binding.rollPending = true
            return
        }
        binding.compose()
        apply(binding)
        view.pointerPosesChanged()
    }

    func state(of layer: LoomLayer) -> LoomPointerState? {
        guard let binding = bindings[ObjectIdentifier(layer)] else { return nil }
        let pose = binding.pose
        let x = pose.x * pose.z, y = pose.y * pose.z
        return LoomPointerState(x: x, y: y, hover: pose.z, roll: binding.roll, pitch: binding.pitchAngle, yaw: binding.yawAngle)
    }

    func remove(_ layer: LoomLayer) {
        bindings.removeValue(forKey: ObjectIdentifier(layer))
        layer.surface?.pointer = nil
        if bindings.isEmpty {
            stop()
            view?.renderer.pointerTransforms = nil
        }
    }

    func move(to point: CGPoint?) {
        guard let view else { return }
        self.point = point
        guard !frozen else { return }
        for binding in bindings.values { binding.aim(point, in: view) }
        startIfNeeded()
    }

    func setFrozen(_ value: Bool) {
        guard frozen != value else { return }
        frozen = value
        if value {
            stop()
        } else {
            move(to: point)
        }
    }

    private func startIfNeeded() {
        guard !frozen, cancel == nil, let view, bindings.values.contains(where: { $0.moving }),
              !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion else { return }
        let tick: (Double) -> Void = { [weak self] dt in self?.step(dt) }
        cancel = view.trust == .untrusted ? view.loomFrames(maxFps: 30, tick) : view.loomScrollFrames(tick)
    }

    private func stop() {
        let old = cancel
        cancel = nil
        old?()
        let pending = bindings.values.filter { $0.rollPending }
        guard !pending.isEmpty else { return }
        LoomFrameCommit.frame(bracket: true) {
            CATransaction.setDisableActions(true)
            for binding in pending {
                binding.rollPending = false
                binding.compose()
                apply(binding)
            }
        }
        view?.pointerPosesChanged()
    }

    func reset() {
        point = nil
        stop()
        LoomFrameCommit.frame(bracket: true) {
            for binding in bindings.values {
                binding.reset()
                apply(binding)
            }
        }
    }

    private func step(_ dt: Double) {
        guard let view else { stop(); return }
        let period = view.frameClock?.framePeriod ?? 0
        let seconds = min(0.1, dt > 0 ? dt : period > 0 ? period : 1 / 60)
        var moving = false
        LoomFrameCommit.frame(bracket: true) {
            CATransaction.setDisableActions(true)
            for binding in bindings.values where binding.moving || binding.rollPending {
                binding.rollPending = false
                if binding.moving {
                    binding.step(seconds)
                } else {
                    binding.compose()
                }
                apply(binding, throttled: true)
                if binding.moving { moving = true }
            }
        }
        if !moving { stop() }
        view.pointerPosesChanged()
    }

    func apply(_ binding: LoomPointerBinding, throttled: Bool = false) {
        guard let layer = binding.layer, let element = layer.owner else { return }
        view?.renderer.applyTransform(element, layer, element.style)
        if binding.hidesWithoutShift {
            let opacity: Float = binding.shiftVisible ? Float(element.style.opacity) : 0
            if layer.opacity != opacity { layer.opacity = opacity }
        }
        if let index = binding.shaderArgument, let shader = layer.shader, binding.shaderDue(throttled: throttled) {
            shader.setPointerArgument(index, binding.argument)
        }
        if let color = binding.color, layer.shader == nil, layer.backgroundColor != color {
            layer.backgroundColor = color
        }
    }
}

extension Renderer {
    func bindPointer(_ layer: LoomLayer, _ element: Element) {
        guard let view = hostView as? LoomView else { return }
        let (spec, controls) = LoomPointerControls.split(element.style.pointerTransform)
        var reference: Element? = element
        if let id = LoomSurfaceValues.field(spec, "reference")?.asString {
            while let candidate = reference, candidate.style.id != id { reference = candidate.parent }
        }
        let previous = layer.surface?.pointer
        guard case .record = spec, let reference else {
            pointerTransforms?.remove(layer)
            if previous?.hasColors == true { layer.backgroundColor = theme.colorOrNil(element.style.background) }
            applyTransform(element, layer, element.style)
            return
        }
        if let binding = previous, binding.specification == spec, binding.reference === reference {
            pointerTransforms?.update(binding, controls)
            if binding.dependsOnSize {
                binding.compose()
                pointerTransforms?.apply(binding)
            } else if binding.hasColors {
                pointerTransforms?.apply(binding)
            }
            return
        }
        let driver = pointerTransforms ?? LoomPointerTransforms(view: view)
        pointerTransforms = driver
        let binding = LoomPointerBinding(layer: layer, reference: reference, specification: spec, colors: pointerColors(spec))
        if previous?.hasColors == true, !binding.hasColors { layer.backgroundColor = theme.colorOrNil(element.style.background) }
        _ = binding.apply(controls)
        driver.bind(binding, to: layer)
        driver.apply(binding)
    }

    private func pointerColors(_ spec: Value) -> [CGColor] {
        guard case let .list(items)? = LoomSurfaceValues.field(spec, "colors"), !items.isEmpty, items.count <= 4096 else { return [] }
        var colors: [CGColor] = []
        colors.reserveCapacity(items.count)
        for item in items {
            guard let ref = ColorRef(item), let color = theme.colorOrNil(ref) else { return [] }
            colors.append(color)
        }
        return colors
    }
}
