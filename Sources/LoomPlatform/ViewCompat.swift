#if !os(macOS)
import UIKit

extension UIView {
    package func setFrameSize(_ newSize: CGSize) { frame.size = newSize }
    package func setBoundsOrigin(_ newOrigin: CGPoint) { bounds.origin = newOrigin }
}
#endif
