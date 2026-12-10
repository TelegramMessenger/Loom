#if os(macOS)
import AppKit

extension NSView {
    package var backingScale: CGFloat { window?.backingScaleFactor ?? NSScreen.main?.backingScaleFactor ?? 2 }
}
#elseif canImport(UIKit)
import UIKit

extension UIView {
    package var backingScale: CGFloat { window?.screen.scale ?? UIScreen.main.scale }
}
#endif
