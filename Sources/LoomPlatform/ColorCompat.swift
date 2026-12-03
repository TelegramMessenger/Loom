#if !os(macOS)
import UIKit

extension UIColor {
    package convenience init(srgbRed red: CGFloat, green: CGFloat, blue: CGFloat, alpha: CGFloat) {
        self.init(red: red, green: green, blue: blue, alpha: alpha)
    }

    package convenience init(deviceRed red: CGFloat, green: CGFloat, blue: CGFloat, alpha: CGFloat) {
        self.init(red: red, green: green, blue: blue, alpha: alpha)
    }

    package static var textColor: UIColor { .label }
    package static var labelColor: UIColor { .label }
    package static var secondaryLabelColor: UIColor { .secondaryLabel }
    package static var linkColor: UIColor { .link }
    package static var selectedTextBackgroundColor: UIColor { UIColor.systemBlue.withAlphaComponent(0.3) }
    package static var controlAccentColor: UIColor { .systemBlue }

    package var alphaComponent: CGFloat { cgColor.alpha }
}

extension CGColor {
    package static let clear = CGColor(gray: 0, alpha: 0)
    package static let black = CGColor(gray: 0, alpha: 1)
}
#endif
