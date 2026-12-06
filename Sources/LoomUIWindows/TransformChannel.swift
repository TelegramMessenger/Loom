import Foundation
import LoomGeometry
import LoomUICore
import UWP
import WindowsFoundation

enum LoomExpressionKind {
    case scalar
    case vector3
    case vector4
    case quaternion
    case matrix

    var type: String {
        switch self {
        case .scalar: return ""
        case .vector3: return "Vector3"
        case .vector4: return "Vector4"
        case .quaternion: return "Quaternion"
        case .matrix: return "Matrix4x4"
        }
    }

    func insert(_ name: String, into set: CompositionPropertySet) {
        switch self {
        case .scalar: try! set.insertScalar(name, 0)
        case .vector3: try! set.insertVector3(name, Vector3(x: 0, y: 0, z: 0))
        case .vector4: try! set.insertVector4(name, Vector4(x: 0, y: 0, z: 0, w: 0))
        case .quaternion: try! set.insertQuaternion(name, Quaternion(x: 0, y: 0, z: 0, w: 1))
        case .matrix: try! set.insertMatrix4x4(name, LoomVisualBacking.matrix(.identity))
        }
    }
}

final class LoomExpressionScratch {
    static let limit = 990
    static let part = 300
    let properties: CompositionPropertySet
    private let thread: LoomCompositionThread
    private var kinds: [String: LoomExpressionKind] = [:]
    private var running: [String] = []
    private var drivers: [LoomAnimationDriver] = []

    init(thread: LoomCompositionThread) {
        self.thread = thread
        properties = try! thread.compositor.createPropertySet()!
    }

    func reset() {
        for name in running { try! properties.stopAnimation(name) }
        running = []
        drivers = []
    }

    func track(_ driver: LoomAnimationDriver) {
        drivers.append(driver)
    }

    func bind(_ expression: ExpressionAnimation) {
        try! expression.setReferenceParameter("clock", thread.clock.properties)
        try! expression.setReferenceParameter("w", properties)
        for driver in drivers { try! expression.setReferenceParameter(driver.name, driver.properties) }
    }

    func hoist(_ text: String, as kind: LoomExpressionKind) -> String {
        let name = "h\(running.count)"
        if kinds[name] != kind {
            kind.insert(name, into: properties)
            kinds[name] = kind
        }
        let expression = try! thread.compositor.createExpressionAnimation(text)!
        bind(expression)
        try! properties.startAnimation(name, expression)
        running.append(name)
        return "w.\(name)"
    }

    func settle(_ text: String, as kind: LoomExpressionKind) -> String {
        text.count > Self.part ? hoist(text, as: kind) : text
    }

    func fit(_ parts: [(String, LoomExpressionKind)], _ build: ([String]) -> String) -> String {
        var texts = parts.map(\.0)
        var text = build(texts)
        while text.count > Self.limit, let index = texts.indices.max(by: { texts[$0].count < texts[$1].count }), texts[index].count > 8 {
            texts[index] = hoist(texts[index], as: parts[index].1)
            text = build(texts)
        }
        return text
    }
}

enum LoomMatrixText {
    static func literal(_ m: LoomTransform3D) -> String {
        let entries = [m.m11, m.m12, m.m13, m.m14, m.m21, m.m22, m.m23, m.m24, m.m31, m.m32, m.m33, m.m34, m.m41, m.m42, m.m43, m.m44]
        return "Matrix4x4(\(entries.map { LoomClockTime.number(Double($0)) }.joined(separator: ", ")))"
    }

    static func quaternion(_ x: Double, _ y: Double, _ z: Double, _ w: Double) -> String {
        "Quaternion(\([x, y, z, w].map(LoomClockTime.number).joined(separator: ", ")))"
    }

    static func translation(_ x: String, _ y: String, _ z: String) -> String {
        "Matrix4x4.CreateTranslation(Vector3(\(x), \(y), \(z)))"
    }

    static func compose(translation: String, scale: String, skew: [String]?, perspective: [String]?, rotation: String) -> String {
        var factors = ["Matrix4x4.CreateScale(\(scale))"]
        if let k = skew {
            factors.append("Matrix4x4(1, 0, 0, 0, \(k[0]), 1, 0, 0, \(k[1]), \(k[2]), 1, 0, 0, 0, 0, 1)")
        }
        factors.append("Matrix4x4.CreateFromQuaternion(\(rotation))")
        factors.append("Matrix4x4.CreateTranslation(\(translation))")
        if let p = perspective {
            factors.append("Matrix4x4(1, 0, 0, \(p[0]), 0, 1, 0, \(p[1]), 0, 0, 1, \(p[2]), 0, 0, 0, \(p[3]))")
        }
        return "(" + factors.joined(separator: " * ") + ")"
    }

    static func flattened(_ keys: [LoomTransform3D]) -> [[Double]]? {
        var rows: [[Double]] = []
        var previous: SIMD4<Double>?
        for key in keys {
            guard let d = LoomDecomposedTransform(key) else { return nil }
            var q = d.quaternion
            if let previous, (previous * q).sum() < 0 { q = -q }
            previous = q
            rows.append([d.translation.x, d.translation.y, d.translation.z, d.scale.x, d.scale.y, d.scale.z,
                         d.skew.x, d.skew.y, d.skew.z, d.perspective.x, d.perspective.y, d.perspective.z, d.perspective.w,
                         q.x, q.y, q.z, q.w])
        }
        return rows
    }
}

struct LoomTransformChannel {
    private(set) var constant: LoomTransform3D?
    private var parts: [LoomAnimatedChannel]?
    private var dynamic: String?
    private(set) var failed = false

    private static let indices: [String: [Int]] = [
        "translation.x": [0], "translation.y": [1], "translation.z": [2],
        "scale.x": [3], "scale.y": [4], "scale.z": [5], "scale": [3, 4, 5],
        "rotation.x": [6], "rotation.y": [7], "rotation.z": [8], "rotation": [8],
    ]

    init(_ model: LoomTransform3D) {
        constant = model
    }

    var animated: Bool {
        !failed && (dynamic != nil || parts?.contains(where: \.animated) == true)
    }

    mutating func settle(_ scratch: LoomExpressionScratch) {
        if let text = dynamic { dynamic = scratch.settle(text, as: .matrix) }
        guard parts != nil else { return }
        for index in parts!.indices { parts![index].settle(scratch) }
    }

    var text: String {
        if let dynamic { return dynamic }
        if let p = parts?.map(\.text) {
            return "(" + [
                "Matrix4x4.CreateScale(Vector3(\(p[3]), \(p[4]), \(p[5])))",
                "Matrix4x4.CreateRotationX(\(p[6]))",
                "Matrix4x4.CreateRotationY(\(p[7]))",
                "Matrix4x4.CreateRotationZ(\(p[8]))",
                LoomMatrixText.translation(p[0], p[1], p[2]),
            ].joined(separator: " * ") + ")"
        }
        return LoomMatrixText.literal(constant ?? .identity)
    }

    mutating func apply(_ matrix: String, gate: String?, additive: Bool) {
        let current = text
        let next = additive ? "(\(matrix) * \(current))" : matrix
        dynamic = gate.map { "(\($0) ? \(next) : \(current))" } ?? next
        constant = nil
        parts = nil
    }

    mutating func component(_ name: String, _ apply: (inout LoomAnimatedChannel, String?) -> Void) {
        guard !failed else { return }
        guard let indices = Self.indices[name] else {
            failed = true
            return
        }
        if parts == nil {
            guard dynamic == nil else { return }
            guard let c = LoomTransformComponents(constant ?? .identity) else {
                failed = true
                return
            }
            parts = [c.translation.x, c.translation.y, c.translation.z, c.scale.x, c.scale.y, c.scale.z,
                     c.rotation.x, c.rotation.y, c.rotation.z].map(LoomAnimatedChannel.init)
        }
        let average = indices.count == 3 ? "((\(parts![3].text) + \(parts![4].text) + \(parts![5].text)) / 3)" : nil
        for index in indices { apply(&parts![index], average) }
    }
}
