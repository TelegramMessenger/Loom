#if os(macOS)
import LoomPlatform
import LoomUI

extension LoomScenePlugin {
    static func backingScale(of view: LoomView) -> CGFloat {
        view.window?.backingScaleFactor ?? NSScreen.main?.backingScaleFactor ?? 2
    }
}
#endif
