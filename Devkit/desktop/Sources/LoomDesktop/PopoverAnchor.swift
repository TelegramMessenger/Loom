import Foundation
import LoomCore

extension Screen {
    func popoverAnchorFrame(for element: Element) -> CGRect? {
        var source = self
        var target = element
        var frame = CGRect.infinite
        while true {
            guard !target.frame.isEmpty, !target.isInactiveAlternative,
                  LoomLazyAnchor.isAttached(target, in: source.runtime) else { return nil }
            let viewport = CGRect(origin: .zero, size: source.viewport)
            let visible = LoomElementReach(target, in: viewport) { element in
                source.window(element).bounds(CGRect(origin: .zero, size: element.frame.size))
            }.visibleFrame
            guard !visible.isEmpty else { return nil }
            frame = frame.intersection(source.placement.bounds(visible))
            guard !frame.isEmpty else { return nil }
            guard let parent = source.parent else { return frame }
            guard let host = source.hostElement, parent.nested[Painter.source(host)] === source else { return nil }
            source = parent
            target = host
        }
    }
}
