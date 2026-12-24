import LoomCore
import LoomUI

extension LoomScenePlugin: LoomSpatialAudioSource {
    public var spatialIs3D: Bool { true }

    public var spatialPaused: Bool {
        if let c = container, case let .record(r) = c.style.scene3d, let p = r["paused"] { return p.isTruthy }
        return config.paused
    }

    public func spatialContains(_ element: Element) -> Bool {
        scene.existing(element) != nil
    }

    public func spatialPosition(of element: Element) -> SIMD3<Float>? {
        scene.existing(element)?.worldPosition
    }

    public func spatialListener() -> LoomAudioListener? {
        LoomAudioListener(eye: eye, target: lookTarget)
    }
}
