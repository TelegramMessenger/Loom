import Foundation
import LoomCore

struct LoomMediaScrollGeometry {
    static func raisedBounds(documentBounds: CGRect, containerBounds: CGRect) -> CGRect {
        var area = documentBounds
        area.size.height = max(area.height, containerBounds.height)
        return area
    }

    private var visible: CGRect?

    mutating func clip(to rect: CGRect) {
        visible = visible.map { $0.intersection(rect) } ?? rect
    }

    func visibleClipMask(in bounds: CGRect) -> CGRect? {
        guard let visible, !visible.contains(bounds) else { return nil }
        return visible.isNull ? .zero : visible
    }
}

extension LoomMediaScrollGeometry {
    init<Layer: AnyObject>(above scroll: Layer, upTo root: Layer?, parent: (Layer) -> Layer?, clips: (Layer) -> CGRect?) {
        self.init()
        var ancestor = parent(scroll)
        while let layer = ancestor, layer !== root {
            if let rect = clips(layer) { clip(to: rect) }
            ancestor = parent(layer)
        }
    }
}

enum LoomMediaScrollPolicy {
    static func pruneRaisedDecision(live: Bool, empty: @autoclosure () -> Bool) -> Bool {
        !live && empty()
    }

    static func container<Layer>(for element: Element, mediaFollowsScroll: Bool, hostedViewsFollowScroll: Bool,
                                 layer: (Element) -> (value: Layer, horizontal: Bool, attached: Bool)?) -> (Element, Layer)? {
        guard hostedViewsFollowScroll || (mediaFollowsScroll && element.kind == .media) else { return nil }
        var parent = element.parent
        while let scroll = parent {
            if scroll.kind == .scroll {
                guard let candidate = layer(scroll), !candidate.horizontal, candidate.attached else { return nil }
                return (scroll, candidate.value)
            }
            parent = scroll.parent
        }
        return nil
    }
}
