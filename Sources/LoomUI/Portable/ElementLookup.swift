import Foundation
import LoomCore

enum LoomElementLookup {
    static func findElement(in root: Element, id: String) -> Element? {
        var found: Element?
        root.forEachDescendant {
            if found == nil, $0.style.id == id {
                found = $0
            }
        }
        return found
    }
}
