import Foundation
import LoomCore

typealias LoomSampledTrack = LoomSampledKeyframeTrack<LoomLayer>

final class LoomSampledKeyframes {
    static var enabled = true
    weak var renderer: Renderer?
    private var tracks: [ObjectIdentifier: LoomSampledTrack] = [:]
    private var anchors: [ObjectIdentifier: (LoomKeyframeTimeline, CFTimeInterval)] = [:]

    func timeline(_ track: LoomSampledTrack) -> (LoomKeyframeTimeline, CFTimeInterval)? {
        guard let clock = track.clock, let timeline = clock.style.keyframes?.timeline else { return nil }
        let key = ObjectIdentifier(clock)
        if let known = anchors[key], known.0 == timeline { return known }
        let anchored = (timeline, local(timeline.since))
        anchors[key] = anchored
        return anchored
    }
    private var stop: (() -> Void)?

    var count: Int { tracks.count }
    var running: Bool { stop != nil }

    init(renderer: Renderer) {
        self.renderer = renderer
    }

    var now: CFTimeInterval { local(LoomHostClock.now) }

    func local(_ media: CFTimeInterval) -> CFTimeInterval {
        guard let view = renderer?.hostView as? LoomView, let layer = view.layer else { return media }
        if layer.speed == 0 { return layer.timeOffset }
        return layer.convertTime(media, from: nil)
    }

    func add(_ track: LoomSampledTrack, to layer: LoomLayer) {
        layer.sampledTrack = track
        tracks[ObjectIdentifier(layer)] = track
        track.apply(at: now, timeline: timeline(track), force: true)
        if track.finished {
            finish(track, layer)
            return
        }
        if stop == nil, let view = renderer?.hostView as? LoomView {
            stop = view.loomFrames(maxFps: 0) { [weak self] _ in self?.tick() }
        }
    }

    func reapply(_ layer: LoomLayer) {
        guard let track = layer.sampledTrack else { return }
        track.apply(at: now, timeline: timeline(track), force: true)
        if track.finished { finish(track, layer) }
    }

    func cancel(_ layer: LoomLayer) {
        guard let track = layer.sampledTrack else { return }
        layer.sampledTrack = nil
        tracks[ObjectIdentifier(layer)] = nil
        restore(track, layer)
        stopIfIdle()
    }

    func retime(_ owner: Element) {
        let time = now
        for (_, track) in tracks where track.clock === owner {
            guard let layer = track.layer, layer.sampledTrack === track else { continue }
            track.apply(at: time, timeline: timeline(track), force: true)
            if track.finished { finish(track, layer) }
        }
    }

    func tick() {
        let target = (renderer?.hostView as? LoomView)?.frameClock?.frameTarget ?? 0
        let time = local(target > 0 ? target : LoomHostClock.now)
        for (id, track) in tracks {
            guard let layer = track.layer, layer.sampledTrack === track else {
                tracks[id] = nil
                continue
            }
            track.apply(at: time, timeline: track.clock == nil ? nil : timeline(track), force: false)
            if track.finished { finish(track, layer) }
        }
        stopIfIdle()
    }

    private func finish(_ track: LoomSampledTrack, _ layer: LoomLayer) {
        layer.sampledTrack = nil
        tracks[ObjectIdentifier(layer)] = nil
        restore(track, layer)
        stopIfIdle()
    }

    private func stopIfIdle() {
        guard tracks.isEmpty else { return }
        anchors.removeAll()
        guard let stop else { return }
        self.stop = nil
        stop()
    }

    private func restore(_ track: LoomSampledTrack, _ layer: LoomLayer) {
        LoomLayerTransaction.begin(animated: false)
        if let e = layer.owner {
            if track.writesOpacity {
                let opacity = Float(e.style.opacity)
                if layer.modelOpacity != opacity { layer.opacity = opacity }
            }
            if track.writesTransform { renderer?.applyTransform(e, layer, e.style) }
        }
        track.group?.remove()
        track.group = nil
        if track.writesText, let text = layer as? TextLayer { text.endSampledText() }
        LoomLayerTransaction.commit()
    }
}

extension Renderer {
    func sampleKeyframes(_ e: Element, _ l: LoomLayer, _ k: LoomKeyframes) -> LoomKeyframes? {
        guard LoomSampledKeyframes.enabled, k.canBeSampled(scrubbed: e.style.scrub != nil),
              let view = hostView as? LoomView, view.trust != .untrusted else { return nil }
        var parts = LoomSampledParts<LoomLayer>(k, mirrored: e.mirroredInParent)
        let texts = k.lists["text"], text = l as? TextLayer
        if let texts, let text, (text.box?.string.length ?? 0) == 0, text.glyphs == nil, text.textTrack == nil, !TextLayer.reducesMotion(),
           text.bounds.width > 0, text.bounds.height > 0, let drawn = textFrames(e, text, texts) {
            parts.takeText(drawn)
            text.beginSampledText()
        }
        guard !parts.isEmpty else { return nil }
        var group: LoomSampledTrack.Group?
        if let texts, let text, let copies = parts.copies(draw: { textFrames(e, text, texts, color: ColorRef($0).map { theme.color($0, default: "secondary") } ?? theme.color(nil, default: "secondary")) }) {
            let makeLayer = {
                let c = LoomPlaneLayer.make()
                c.anchorPoint = .zero
                c.frame = text.bounds
                c.contentsGravity = .center
                c.contentsScale = text.contentsScale
                c.opacity = 0
                return c
            }
            let head = makeLayer()
            let others = copies.offsets.map { _ in makeLayer() }
            LoomLayerTransaction.still {
                text.addSublayer(head)
                others.forEach { text.addSublayer($0) }
                text.opacity = 1
            }
            group = LoomSampledTrack.Group(head: head, copies: others, frames: copies.frames, offsets: copies.offsets, fades: copies.fades)
        }
        let track = parts.track(on: l, of: e, longest: limits.duration, most: limits.repeats) { since in since.map { l.convertTime($0, from: nil) } ?? view.animationLocalTime }
        track.group = group
        sampled.add(track, to: l)
        return parts.rest
    }
}
