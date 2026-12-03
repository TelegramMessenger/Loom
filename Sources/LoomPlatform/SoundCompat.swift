#if os(macOS)
import AppKit

package enum LoomSound {
    package static func beep() {
        NSSound.beep()
    }
}
#else
import UIKit

package enum LoomSound {
    package static func beep() {
        UINotificationFeedbackGenerator().notificationOccurred(.error)
    }
}
#endif
