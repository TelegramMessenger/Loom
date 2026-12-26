#if os(Linux) || os(Windows)
import Foundation
import PlatformServices

package final class HiddenPreview: PlatformVideoSurface {
    package func show(_ frame: PlatformVideoFrame) {}
    package func clear() {}
}

package enum CameraRecording {
    package static var makeLayer: () -> PlatformVideoSurface = { HiddenPreview() }
}

package extension HostServices {
    func storyCamera() -> PlatformStoryCamera {
        let layer = CameraRecording.makeLayer()
        return PortableStoryCamera(previewLayer: layer, surface: layer, devices: captureDevices, permissions: capturePermissions, makeSession: makeCameraSession,
                                   makePhoto: { [base] in CameraStill($0)?.jpeg(base) })
    }

    func roundMessages(makeWriter: @escaping PlatformMovieOpener, join: @escaping PortableVideoMessageMovies.Join) -> PlatformVideoMessageMovies {
        PortableVideoMessageMovies(makeLayer: CameraRecording.makeLayer, devices: captureDevices, permissions: capturePermissions, makeSession: makeCameraSession, makeWriter: makeWriter, join: join)
    }
}
#endif
