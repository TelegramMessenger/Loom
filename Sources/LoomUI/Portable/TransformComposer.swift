import Foundation
import LoomCore
import LoomGeometry

protocol LoomTransformHost: LoomFrameDriver {
    static func localTransform(_ e: Element, _ s: ElementStyle, pose: Bool) -> LoomTransform3D?
    func setTransform(_ transform: LoomTransform3D, of e: Element)
}

struct LoomTransformSource {
    let plugin: AnyObject
    let ownsPose: () -> Bool
    let transform: (Element) -> LoomTransform3D?
    let hitTransform: (Element) -> LoomTransform3D?
    let contentTransform: (Element) -> CGAffineTransform?
}

final class LoomTransformComposer {
    struct Tween {
        var from: LoomTransform3D
        var to: LoomTransform3D
        var start: Double
        var curve: LoomCurve
        weak var element: Element?
    }

    private weak var host: LoomTransformHost?
    private let hostType: LoomTransformHost.Type
    let transformers: [LoomTransformSource]
    let hitters: [LoomTransformSource]
    private var tweens: [ObjectIdentifier: Tween] = [:]
    private var lastLocal: [ObjectIdentifier: LoomTransform3D] = [:]
    private var stopFrames: (() -> Void)?
    static var now: () -> Double = { LoomTraceClock.uptime() }

    init(host: LoomTransformHost, transformers: [LoomTransformSource], hitters: [LoomTransformSource]) {
        self.host = host
        hostType = type(of: host)
        self.transformers = transformers
        self.hitters = hitters
    }

    deinit { stopFrames?() }

    func stop() {
        stopFrames?()
        stopFrames = nil
        tweens.removeAll()
        lastLocal.removeAll()
    }

    var tweenCount: Int { tweens.count }

    func hasTween(for id: ObjectIdentifier) -> Bool { tweens[id] != nil }

    private func contributions(_ e: Element, replacing plugin: AnyObject?, with own: LoomTransform3D?) -> (LoomTransform3D, Bool)? {
        var acc: LoomTransform3D?
        var owns = false
        for p in transformers {
            let t = p.plugin === plugin ? own : p.transform(e)
            guard let t else { continue }
            acc = acc.map { $0.concatenating(t) } ?? t
            if p.ownsPose() { owns = true }
        }
        return acc.map { ($0, owns) }
    }

    private func local(_ e: Element, _ s: ElementStyle, owns: Bool) -> LoomTransform3D {
        if !tweens.isEmpty, let t = tweens[ObjectIdentifier(e)] { return value(t, at: LoomTransformComposer.now()) }
        return hostType.localTransform(e, s, pose: !owns) ?? .identity
    }

    private func applying(_ contributed: LoomTransform3D, to local: LoomTransform3D) -> LoomTransform3D {
        local.isIdentity ? contributed : local.concatenating(contributed)
    }

    func transform(_ e: Element, _ s: ElementStyle, curve: LoomCurve?) -> LoomTransform3D? {
        let contributed = contributions(e, replacing: nil, with: nil)
        let id = ObjectIdentifier(e)
        guard s.animation > 0 || curve != nil else {
            guard let (c, owns) = contributed else { return nil }
            return applying(c, to: hostType.localTransform(e, s, pose: !owns) ?? .identity)
        }
        let target = hostType.localTransform(e, s, pose: !(contributed?.1 ?? (s.body != .null))) ?? .identity
        let now = LoomTransformComposer.now()
        if contributed != nil, let curve, curve.duration + curve.delay > 0, let last = lastLocal[id], last != target {
            let from = tweens[id].map { value($0, at: now) } ?? last
            tweens[id] = Tween(from: from, to: target, start: now, curve: curve, element: e)
            startClock()
        }
        lastLocal[id] = target
        guard let (c, _) = contributed else { return nil }
        return applying(c, to: tweens[id].map { value($0, at: now) } ?? target)
    }

    func compose(_ e: Element, from plugin: AnyObject, ownsPose: Bool, _ t: LoomTransform3D) -> LoomTransform3D {
        var c = t
        var owns = ownsPose
        if transformers.count > 1, let (all, o) = contributions(e, replacing: plugin, with: t) {
            c = all
            owns = o
        }
        return applying(c, to: local(e, e.style, owns: owns))
    }

    func contentTransform(_ e: Element) -> CGAffineTransform? {
        for p in hitters { if let t = p.contentTransform(e) { return t } }
        return nil
    }

    func hitTransform(_ e: Element) -> LoomTransform3D? {
        var acc: LoomTransform3D?
        var owns = false
        for p in hitters {
            guard let t = p.hitTransform(e) else { continue }
            acc = acc.map { $0.concatenating(t) } ?? t
            if p.ownsPose() { owns = true }
        }
        guard let c = acc else { return nil }
        return applying(c, to: local(e, e.style, owns: owns))
    }

    private func startClock() {
        guard stopFrames == nil, let host else { return }
        stopFrames = host.loomFrames(maxFps: 0) { [weak self] _ in self?.frame() }
    }

    func frame() {
        let now = LoomTransformComposer.now()
        LoomLayerTransaction.begin(animated: false)
        var done: [ObjectIdentifier] = []
        for (id, t) in tweens {
            guard let e = t.element else { done.append(id); continue }
            let finished = now >= t.start + t.curve.delay + t.curve.duration
            if finished { done.append(id) }
            guard e.renderObject != nil, let (c, _) = contributions(e, replacing: nil, with: nil) else { continue }
            host?.setTransform(applying(c, to: finished ? t.to : value(t, at: now)), of: e)
        }
        for id in done { tweens[id] = nil }
        LoomLayerTransaction.commit()
        if tweens.isEmpty {
            stopFrames?()
            stopFrames = nil
        }
    }

    func value(_ t: Tween, at now: Double) -> LoomTransform3D {
        let k = CGFloat(t.curve.progress(at: now - t.start))
        if k >= 1 { return t.to }
        return LoomTransformComposer.mix(t.from, t.to, k)
    }

    static func mix(_ a: LoomTransform3D, _ b: LoomTransform3D, _ k: CGFloat) -> LoomTransform3D {
        func m(_ x: CGFloat, _ y: CGFloat) -> CGFloat { x + (y - x) * k }
        return LoomTransform3D(
            m11: m(a.m11, b.m11), m12: m(a.m12, b.m12), m13: m(a.m13, b.m13), m14: m(a.m14, b.m14),
            m21: m(a.m21, b.m21), m22: m(a.m22, b.m22), m23: m(a.m23, b.m23), m24: m(a.m24, b.m24),
            m31: m(a.m31, b.m31), m32: m(a.m32, b.m32), m33: m(a.m33, b.m33), m34: m(a.m34, b.m34),
            m41: m(a.m41, b.m41), m42: m(a.m42, b.m42), m43: m(a.m43, b.m43), m44: m(a.m44, b.m44))
    }

    static func bezier(_ x1: Double, _ y1: Double, _ x2: Double, _ y2: Double, _ x: Double) -> Double {
        LoomCurve.bezier(x1, y1, x2, y2, x)
    }
}
