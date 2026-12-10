#if canImport(UIKit)
import UIKit

package func NSEdgeInsetsEqual(_ a: UIEdgeInsets, _ b: UIEdgeInsets) -> Bool {
    a == b
}
#endif
