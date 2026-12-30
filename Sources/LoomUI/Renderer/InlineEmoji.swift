import Foundation
import LoomCore

struct InlineEmoji {
    typealias Item = (rect: CGRect, id: String, spoiler: Bool)

    struct Picture: Equatable {
        let id: UInt32
        let frame: CGRect
    }
}

extension Painter {
    func emoji(_ items: [InlineEmoji.Item], of e: Element, at origin: CGPoint, tint: Ink?) -> [InlineEmoji.Picture?] {
        items.isEmpty ? [] : mountEmoji?(items, e, origin, tint ?? state(of: e)?.tint) ?? []
    }
}
