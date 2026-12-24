import LoomCore
import LoomSIMD
import LoomUI

extension LoomAudioListener {
    init(eye: F3, target: F3) {
        let way = target - eye
        let length = simd_length(way)
        let forward = length > 1e-5 ? way / length : F3(0, 0, -1)
        self.init(position: eye, forward: forward, up: abs(forward.y) > 0.999 ? F3(0, 0, -1) : F3(0, 1, 0))
    }
}

extension SceneDriver3D: LoomSpatialAudioSource {
    public var spatialIs3D: Bool { true }
    public var spatialPaused: Bool { paused }

    public func spatialContains(_ element: Element) -> Bool { scene.existing(element) != nil }

    public func spatialPosition(of element: Element) -> SIMD3<Float>? { scene.existing(element)?.worldPosition }

    public func spatialListener() -> LoomAudioListener? {
        if let looked { return LoomAudioListener(eye: looked.eye, target: looked.target) }
        guard !camera.follow.isEmpty else { return LoomAudioListener(eye: camera.position, target: camera.target) }
        let hero = scene.node(camera.follow)?.worldPosition ?? camera.target
        return LoomAudioListener(eye: hero + camera.offset, target: hero + camera.target)
    }
}
