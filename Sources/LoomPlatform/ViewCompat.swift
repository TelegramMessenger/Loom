#if !os(macOS)
import UIKit

extension UIView {
    package var isFlipped: Bool { true }
    package var isHiddenOrHasHiddenAncestor: Bool { isHidden || superview?.isHiddenOrHasHiddenAncestor == true }

    package func setFrameSize(_ newSize: CGSize) {
        frame.size = newSize
    }
}
#endif
