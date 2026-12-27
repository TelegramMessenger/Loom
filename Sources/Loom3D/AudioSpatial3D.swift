import LoomCore
import LoomUI

extension LoomScenePlugin: SceneSpatialSource3D {
    public func spatialListener() -> LoomAudioListener? {
        LoomAudioListener(eye: eye, target: lookTarget)
    }
}
