import CLoomBridge
import LoomSIMD

struct LoomAudioPlacement: Equatable {
    let pan: Float
    let attenuation: Float

    init(pan: Float, offset: SIMD3<Float>?, range: Float, rolloff: Float) {
        let placed = loom_mixer_placement(pan, LoomMixerPoint(offset ?? .zero), offset == nil ? 0 : range, rolloff)
        (self.pan, attenuation) = (placed.pan, placed.attenuation)
    }

    func point(around listener: SIMD3<Float>, forward: SIMD3<Float>, up: SIMD3<Float>) -> SIMD3<Float> {
        let point = loom_mixer_point(pan, LoomMixerPoint(listener), LoomMixerPoint(forward), LoomMixerPoint(up))
        return SIMD3(point.x, point.y, point.z)
    }
}

extension LoomMixerPoint {
    fileprivate init(_ point: SIMD3<Float>) { self.init(x: point.x, y: point.y, z: point.z) }
}

@inline(__always) func clamp<T: Comparable>(_ v: T, _ lo: T, _ hi: T) -> T { min(max(v, lo), hi) }
