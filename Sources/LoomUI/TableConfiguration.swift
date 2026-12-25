import Foundation
import LoomCore

extension LoomView {
    func adoptHostOptions(_ meta: LoomRecord) {
        if let delay = meta["imageReleaseDelay"]?.asFiniteDouble { imageReleaseDelay = delay }
        if let value = meta["nativesFollowAncestorScale"] { nativesFollowAncestorScale = value.isTruthy }
        if let value = meta["updateNativesOnScroll"] { updatesNativeContentOnScroll = value.isTruthy }
    }
}
