import Foundation
import LoomCore

extension Element {
    func touchRows(of lists: [Element]) {
        func touch(_ element: Element) {
            element.touched = true
            guard element.renderObject == nil, element.rendered || element.kind.isTransparent else { return }
            let children = element.children
            var i = 0
            while i < children.count {
                touch(children[i])
                i += 1
            }
        }
        for rows in lists where rows.verticalListPlace?.scroll === self {
            for row in rows.children { touch(row) }
            var ancestor: Element? = rows
            while let element = ancestor, element !== self {
                element.touched = true
                ancestor = element.parent
            }
        }
    }
}
