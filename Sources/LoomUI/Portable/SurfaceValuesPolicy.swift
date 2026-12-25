import Foundation
import LoomCore

enum LoomSurfaceValues {
    static func field(_ v: Value, _ names: String...) -> Value? {
        guard case let .record(r) = v else { return nil }
        for n in names { if let x = r[n] { return x } }
        return nil
    }

    static func number(_ v: Value, _ names: String..., default d: CGFloat) -> CGFloat {
        guard case let .record(r) = v else { return d }
        for n in names { if let x = r[n]?.asCoordinate { return x } }
        return d
    }
}

enum LoomSurfaceStyle {
    enum Sampling: String { case nearest, linear, trilinear }
    enum Blend: Equatable {
        case named(String)
        case filter(String)
    }

    static func dashPattern(_ v: Value) -> [Double]? { LoomStrokeDash(v)?.pattern }

    static func samplingFilters(_ name: String) -> (minify: Sampling, magnify: Sampling) {
        switch name {
        case "nearest": return (.nearest, .nearest)
        case "trilinear": return (.trilinear, .linear)
        default: return (.linear, .linear)
        }
    }

    static func blendFilter(_ name: String) -> Blend? {
        switch LoomBlendMode.filter(name) {
        case let .named(key): return .named(key)
        case let .filter(key): return .filter(key)
        case nil: return nil
        }
    }
}
