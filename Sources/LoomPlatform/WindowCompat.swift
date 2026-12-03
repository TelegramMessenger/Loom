#if !os(macOS)
import UIKit

extension UIWindow {
    package var backingScaleFactor: CGFloat { screen.scale }
}
#endif
