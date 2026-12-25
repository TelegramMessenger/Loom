import Foundation
import LoomCore
import LoomGeometry

enum LoomDropPlan {
    static func makeContents(
        fileURLPaths: [String],
        legacyFilenames: [String],
        hasImageType: Bool,
        hasStringType: Bool,
        stringValue: String?,
        boardName: String
    ) -> LoomDropContents {
        let files = fileURLPaths.isEmpty ? legacyFilenames : fileURLPaths
        return LoomDropContents(files: files, hasImage: hasImageType, text: hasStringType ? stringValue ?? "" : nil, board: boardName)
    }

    static func acceptsKind(_ kinds: UInt8, _ flag: UInt8) -> Bool {
        kinds & flag != 0
    }
}

struct LoomDropShieldPlan {
    private(set) var kinds: UInt8 = 0
    private var union = CGRect.null

    static func covers(_ element: Element) -> Bool {
        let style = element.style
        return element.rendered && (style.onDrop != nil || style.onDropHover != nil) && !style.disabled && !style.hidden
    }

    mutating func cover(_ frame: CGRect, kinds: UInt8) {
        union = union.union(frame)
        self.kinds |= kinds
    }

    func area(in bounds: CGRect) -> CGRect? {
        let area = union.intersection(bounds)
        return area.isNull || area.isEmpty ? nil : area
    }
}
