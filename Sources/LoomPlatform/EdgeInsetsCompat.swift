#if !os(macOS)
import UIKit

package func NSEdgeInsetsEqual(_ a: UIEdgeInsets, _ b: UIEdgeInsets) -> Bool {
    a == b
}
#endif
