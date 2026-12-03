#if os(iOS)
import LoomPlatform
import LoomUI

extension LoomScenePlugin {
    static func backingScale(of view: LoomView) -> CGFloat {
        view.window?.backingScaleFactor ?? UIScreen.main.scale
    }
}
#endif
