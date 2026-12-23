import Foundation
import LoomCore
import LoomCoreAnimationCA
import LoomGeometry

final class LoomTransformComposer {
    private struct Entry {
        let tween: LoomTransformTween
        weak var element: Element?
    }

    weak var view: LoomView?
    let transformers: [LoomViewPlugin]
    let hitters: [LoomViewPlugin]
    private var tweens: [ObjectIdentifier: Entry] = [:]
    private var lastLocal: [ObjectIdentifier: LoomTransform3D] = [:]
    private var stopFrames: (() -> Void)?
    static var now: () -> Double = { ProcessInfo.processInfo.systemUptime }

    init(view: LoomView, transformers: [LoomViewPlugin], hitters: [LoomViewPlugin]) {
        self.view = view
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

    private func contributions(_ e: Element, replacing plugin: LoomViewPlugin?, with own: LoomTransform3D?) -> (LoomTransform3D, Bool)? {
        var acc: LoomTransform3D?
        var owns = false
        for p in transformers {
            let t = p === plugin ? own : p.transform(for: e).map { LoomTransform3D($0) }
            guard let t else { continue }
            acc = acc.map { $0.concatenating(t) } ?? t
            if p.ownsPose { owns = true }
        }
        return acc.map { ($0, owns) }
    }

    private func pose(_ e: Element, _ s: ElementStyle, own: Bool) -> LoomTransform3D {
        Renderer.localTransform(e, s, pose: own).map { LoomTransform3D($0) } ?? .identity
    }

    private func local(_ e: Element, _ s: ElementStyle, owns: Bool) -> LoomTransform3D {
        if !tweens.isEmpty, let t = tweens[ObjectIdentifier(e)] { return t.tween.value(at: LoomTransformComposer.now()) }
        return pose(e, s, own: !owns)
    }

    func transform(_ e: Element, _ s: ElementStyle, curve: LoomCurve?) -> LoomTransform3D? {
        let contributed = contributions(e, replacing: nil, with: nil)
        let id = ObjectIdentifier(e)
        guard s.animation > 0 || curve != nil else {
            guard let (c, owns) = contributed else { return nil }
            let target = pose(e, s, own: !owns)
            return target.isIdentity ? c : target.concatenating(c)
        }
        let target = pose(e, s, own: !(contributed?.1 ?? (s.body != .null)))
        let now = LoomTransformComposer.now()
        if contributed != nil, let curve, curve.duration + curve.delay > 0, let last = lastLocal[id], last != target {
            let from = tweens[id].map { $0.tween.value(at: now) } ?? last
            tweens[id] = Entry(tween: LoomTransformTween(from: from, to: target, start: now, curve: curve), element: e)
            startClock()
        }
        lastLocal[id] = target
        guard let (c, _) = contributed else { return nil }
        let shown = tweens[id].map { $0.tween.value(at: now) } ?? target
        return shown.isIdentity ? c : shown.concatenating(c)
    }

    func compose(_ e: Element, from plugin: LoomViewPlugin, _ t: LoomTransform3D) -> LoomTransform3D {
        var c = t
        var owns = plugin.ownsPose
        if transformers.count > 1, let (all, o) = contributions(e, replacing: plugin, with: t) {
            c = all
            owns = o
        }
        let l = local(e, e.style, owns: owns)
        return l.isIdentity ? c : l.concatenating(c)
    }

    func contentTransform(_ e: Element) -> CGAffineTransform? {
        for p in hitters { if let t = p.contentTransform(for: e) { return t } }
        return nil
    }

    func hitTransform(_ e: Element) -> LoomTransform3D? {
        if hitters.count == 1 {
            let p = hitters[0]
            guard let c = p.hitTransform(for: e).map({ LoomTransform3D($0) }) else { return nil }
            let l = local(e, e.style, owns: p.ownsPose)
            return l.isIdentity ? c : l.concatenating(c)
        }
        var acc: LoomTransform3D?
        var owns = false
        for p in hitters {
            guard let t = p.hitTransform(for: e).map({ LoomTransform3D($0) }) else { continue }
            acc = acc.map { $0.concatenating(t) } ?? t
            if p.ownsPose { owns = true }
        }
        guard let c = acc else { return nil }
        let l = local(e, e.style, owns: owns)
        return l.isIdentity ? c : l.concatenating(c)
    }

    private func startClock() {
        guard stopFrames == nil, let view else { return }
        stopFrames = view.loomFrames(maxFps: 0) { [weak self] _ in self?.frame() }
    }

    func frame() {
        let now = LoomTransformComposer.now()
        LoomLayerTransaction.begin(animated: false)
        var done: [ObjectIdentifier] = []
        for (id, t) in tweens {
            guard let e = t.element else { done.append(id); continue }
            let finished = t.tween.hasEnded(at: now)
            if finished { done.append(id) }
            guard let l = e.renderObject as? LoomLayer, let (c, _) = contributions(e, replacing: nil, with: nil) else { continue }
            let shown = finished ? t.tween.to : t.tween.value(at: now)
            let full = shown.isIdentity ? c : shown.concatenating(c)
            if LoomTransform3D(l.transform) != full { l.transform = .init(full) }
        }
        for id in done { tweens[id] = nil }
        LoomLayerTransaction.commit()
        if tweens.isEmpty {
            stopFrames?()
            stopFrames = nil
        }
    }

    static func bezier(_ x1: Double, _ y1: Double, _ x2: Double, _ y2: Double, _ x: Double) -> Double {
        LoomCurve.bezier(x1, y1, x2, y2, x)
    }
}
