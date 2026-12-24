import Foundation
import LoomGeometry

public struct LoomPointerTransformControls: Equatable, Sendable {
    public static let fields: Set<String> = ["roll", "suspended", "frozen"]
    public var roll: Double
    public var suspended: Bool
    public var frozen: Bool

    public init(roll: Double = 0, suspended: Bool = false, frozen: Bool = false) {
        self.roll = roll
        self.suspended = suspended
        self.frozen = frozen
    }

    public static func split(_ specification: Value) -> (specification: Value, controls: LoomPointerTransformControls) {
        guard case let .record(record) = specification, fields.contains(where: { record[$0] != nil }) else {
            return (specification, LoomPointerTransformControls())
        }
        var controls = LoomPointerTransformControls()
        if let roll = record["roll"]?.asDouble, roll.isFinite {
            controls.roll = min(.pi, max(-.pi, roll))
        }
        controls.suspended = record["suspended"]?.isTruthy ?? false
        controls.frozen = record["frozen"]?.isTruthy ?? false
        var rest: [String: Value] = [:]
        for (key, value) in record where !fields.contains(key) { rest[key] = value }
        return (.record(LoomRecord(rest)), controls)
    }
}

public struct LoomPointerTransformSpec: Equatable, Sendable {
    public let pitch: Double
    public let yaw: Double
    public let perspective: Double
    public let depth: Double
    public let scale: Double
    public let parallaxX: Double
    public let parallaxY: Double
    public let spring: Double
    public let origin: CGPoint?
    public let fit: Bool
    public let thickness: Double
    public let shift: Bool
    public let shiftOpacity: Double?
    public let rotate: Double
    public let raw: Bool
    public let shaderArgument: Int?
    public let shaderInterval: Double
    public let colorAxis: Int

    public init(value specification: Value) {
        let record: LoomRecord?
        if case let .record(r) = specification { record = r } else { record = nil }
        func number(_ name: String, _ fallback: Double, _ bounds: ClosedRange<Double>) -> Double {
            guard let n = record?[name]?.asDouble, n.isFinite else { return fallback }
            return min(bounds.upperBound, max(bounds.lowerBound, n))
        }
        pitch = number("pitch", 0, -180...180) * .pi / 180
        yaw = number("yaw", 0, -180...180) * .pi / 180
        perspective = number("perspective", 0, 0...65536)
        depth = number("translateZ", 0, -4096...4096)
        scale = number("scale", 1, 0.01...16)
        parallaxX = number("parallaxX", 0, -4096...4096)
        parallaxY = number("parallaxY", 0, -4096...4096)
        spring = number("returnSpring", 0.3, 0...4)
        if case let .list(items)? = record?["origin"], items.count == 2,
           let ox = items[0].asDouble, let oy = items[1].asDouble, ox.isFinite, oy.isFinite {
            origin = CGPoint(x: min(4, max(-4, ox)), y: min(4, max(-4, oy)))
        } else {
            origin = nil
        }
        fit = record?["fit"]?.isTruthy ?? false
        thickness = number("thickness", 0, -4096...4096)
        shift = record?["shift"]?.isTruthy ?? false
        if let threshold = record?["shiftOpacity"]?.asDouble, threshold.isFinite {
            shiftOpacity = max(0, threshold)
        } else {
            shiftOpacity = nil
        }
        rotate = number("rotate", 0, -720...720) * .pi / 180
        raw = record?["raw"]?.isTruthy ?? false
        let argument = number("shaderArgument", -1, -1...8)
        shaderArgument = (0..<8).contains(argument) && argument.rounded() == argument ? Int(argument) : nil
        let shaderFps = number("shaderFps", 0, 0...480)
        shaderInterval = shaderFps > 0 ? 1 / shaderFps : 0
        colorAxis = number("colorAxis", 0, 0...1) >= 0.5 ? 1 : 0
    }

    public var dependsOnSize: Bool { origin != nil || fit || thickness != 0 || shiftOpacity != nil }
    public var hidesWithoutShift: Bool { shiftOpacity != nil }
}

public struct LoomPointerTransformResult: Equatable, Sendable {
    public let transform: LoomTransform3D?
    public let shiftVisible: Bool

    public init(transform: LoomTransform3D?, shiftVisible: Bool) {
        self.transform = transform
        self.shiftVisible = shiftVisible
    }
}

public struct LoomPointerTransformState: Equatable, Sendable {
    public var pose: SIMD3<Double> = .zero
    public var velocity: SIMD3<Double> = .zero
    public var target: SIMD3<Double> = .zero
    public var hostRoll: Double = 0
    public var documentRoll: Double = 0
    public var roll: Double = 0
    public var suspended = false
    public var frozen = false
    public var shaderElapsed: Double = 0

    public init() {}

    public var moving: Bool { !frozen && (pose != target || velocity != .zero) }

    public mutating func reset() {
        target = .zero
        velocity = .zero
        pose = .zero
    }

    public mutating func adopt(_ other: LoomPointerTransformState) {
        pose = other.pose
        velocity = other.velocity
    }

    @discardableResult
    public mutating func setRoll(_ value: Double) -> Bool {
        hostRoll = value.isFinite ? min(.pi, max(-.pi, value)) : 0
        return sumRolls()
    }

    private mutating func sumRolls() -> Bool {
        let value = min(.pi, max(-.pi, hostRoll + documentRoll))
        guard value != roll else { return false }
        roll = value
        return true
    }

    public mutating func apply(_ controls: LoomPointerTransformControls) -> (aims: Bool, rolls: Bool) {
        let aims = suspended != controls.suspended || frozen != controls.frozen
        suspended = controls.suspended
        frozen = controls.frozen
        documentRoll = controls.roll
        return (aims, sumRolls())
    }

    public mutating func aimNormalized(localPoint: CGPoint, frame: CGRect) {
        guard frame.width > 0, frame.height > 0, frame.contains(localPoint) else {
            target = .zero
            return
        }
        target = SIMD3((localPoint.x - frame.midX) * 2 / frame.width, (localPoint.y - frame.midY) * 2 / frame.height, 1)
    }

    public mutating func shaderDue(spec: LoomPointerTransformSpec, throttled: Bool) -> Bool {
        guard throttled, spec.shaderInterval > 0, moving else {
            shaderElapsed = 0
            return true
        }
        guard shaderElapsed + 0.001 >= spec.shaderInterval else { return false }
        shaderElapsed = min(shaderElapsed - spec.shaderInterval, spec.shaderInterval)
        return true
    }

    public mutating func step(spec: LoomPointerTransformSpec, dt: Double) {
        shaderElapsed += dt
        let delta = target - pose
        if target.z == 0 && spec.spring > 0 {
            let omega = 2 * Double.pi / max(0.01, spec.spring)
            let decay = exp(-omega * dt)
            let slope = velocity + omega * pose
            pose = (pose + slope * dt) * decay
            velocity = (velocity - omega * slope * dt) * decay
            if max(abs(pose.x), abs(pose.y), abs(pose.z), abs(velocity.x), abs(velocity.y), abs(velocity.z)) < 0.0005 {
                reset()
                return
            }
        } else {
            let blend = 1 - pow(target.z == 0 ? 0.9 : 0.8, dt * 60)
            pose.x = abs(delta.x) < 0.0005 ? target.x : pose.x + delta.x * blend
            pose.y = abs(delta.y) < 0.0005 ? target.y : pose.y + delta.y * blend
            pose.z = abs(delta.z) < 0.005 ? target.z : pose.z + delta.z * (1 - pow(0.9, dt * 60))
            velocity = .zero
        }
    }

    public func pitchAngle(spec: LoomPointerTransformSpec) -> Double {
        -spec.pitch * pose.y * pose.z
    }

    public func yawAngle(spec: LoomPointerTransformSpec) -> Double {
        spec.yaw * pose.x * pose.z + (spec.yaw != 0 ? roll : 0)
    }

    public func argument(spec: LoomPointerTransformSpec) -> SIMD4<Float> {
        let x = spec.raw ? pose.x : pose.x * pose.z
        let y = spec.raw ? pose.y : pose.y * pose.z
        return SIMD4(Float(x), Float(y), Float(pose.z), Float(roll))
    }

    public func colorIndex(spec: LoomPointerTransformSpec, count: Int) -> Int? {
        guard count > 0 else { return nil }
        let arg = argument(spec: spec)
        let value = spec.colorAxis == 0 ? arg.x : arg.y
        let position = ((value + 1) * (Float(count - 1) / 2)).rounded()
        guard position.isFinite else { return count / 2 }
        return Int(min(Float(count - 1), max(0, position)))
    }

    public func compose(spec: LoomPointerTransformSpec, size: CGSize, backingScale: CGFloat) -> LoomPointerTransformResult {
        let x = pose.x * pose.z
        let y = pose.y * pose.z
        let rolled = spec.yaw != 0 ? roll : 0
        let angleX = -spec.pitch * y
        let angleY = spec.yaw * x + rolled
        var matrix = LoomTransform3D.identity
        if spec.perspective > 0 {
            let strength = max(pose.z, rolled != 0 ? 1 : 0)
            matrix.m34 = -strength / max(1, spec.perspective)
            if let origin = spec.origin {
                matrix.m31 = (origin.x - 0.5) * size.width * matrix.m34
                matrix.m32 = (origin.y - 0.5) * size.height * matrix.m34
            }
        }
        if spec.pitch != 0 { matrix = matrix.rotatedBy(angle: angleX, x: 1, y: 0, z: 0) }
        if spec.yaw != 0 || rolled != 0 { matrix = matrix.rotatedBy(angle: angleY, x: 0, y: 1, z: 0) }
        let px = spec.raw ? pose.x : x
        let py = spec.raw ? pose.y : y
        matrix = matrix.translatedBy(x: px * spec.parallaxX, y: py * spec.parallaxY, z: pose.z * spec.depth)
        let zoom = 1 + (spec.scale - 1) * pose.z
        matrix = matrix.scaledBy(x: zoom, y: zoom, z: 1)
        if spec.rotate != 0 { matrix = matrix.rotatedBy(angle: spec.rotate * px, x: 0, y: 0, z: 1) }
        let shiftVisible: Bool
        if spec.fit || spec.thickness != 0 {
            var rotation = LoomTransform3D.identity.rotatedBy(angle: angleX, x: 1, y: 0, z: 0)
            rotation = rotation.rotatedBy(angle: angleY, x: 0, y: 1, z: 0)
            let edge = CGPoint(x: -spec.thickness * rotation.m31, y: -spec.thickness * rotation.m32)
            var fitScale: CGFloat = 1
            let half = CGPoint(x: size.width / 2, y: size.height / 2)
            if spec.fit, half.x > 0 {
                var reach: CGFloat = 0
                for corner in [
                    CGPoint(x: -half.x, y: -half.y),
                    CGPoint(x: half.x, y: -half.y),
                    CGPoint(x: -half.x, y: half.y),
                    CGPoint(x: half.x, y: half.y),
                ] {
                    let w = corner.x * matrix.m14 + corner.y * matrix.m24 + matrix.m44
                    let projected = (corner.x * matrix.m11 + corner.y * matrix.m21 + matrix.m41) / (abs(w) < 0.0001 ? 0.0001 : w)
                    reach = max(reach, max(abs(projected), abs(projected + edge.x)))
                }
                fitScale = reach > half.x ? half.x / reach : 1
            }
            if fitScale != 1 { matrix = matrix.concatenating(LoomTransform3D.identity.scaledBy(x: fitScale, y: fitScale, z: 1)) }
            if spec.shift { matrix = matrix.concatenating(LoomTransform3D.identity.translatedBy(x: edge.x * fitScale, y: edge.y * fitScale, z: 0)) }
            shiftVisible = spec.shiftOpacity.map { hypot(edge.x, edge.y) * backingScale > $0 } ?? true
        } else {
            shiftVisible = spec.shiftOpacity == nil
        }
        return LoomPointerTransformResult(transform: matrix.isIdentity ? nil : matrix, shiftVisible: shiftVisible)
    }
}
