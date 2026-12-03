#if !os(macOS)
import UIKit

extension UIView {
    package var isFlipped: Bool { true }
    package var isHiddenOrHasHiddenAncestor: Bool { isHidden || superview?.isHiddenOrHasHiddenAncestor == true }
}
#endif
