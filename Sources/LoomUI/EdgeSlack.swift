import LoomCore
import LoomPlatform

public typealias LoomEdgeSlack = LoomCore.LoomEdgeSlack

extension LoomView {
    public func setEdgeSlack(top: LoomEdgeSlack, bottom: LoomEdgeSlack, in scroll: Element) {
        guard scroll.kind == .scroll else { return }
        let before = scroll.edgeSlack
        scroll.setEdgeSlack(top, bottom)
        let after = scroll.edgeSlack
        if before.top != after.top || before.bottom != after.bottom {
            scroll.invalidateLayout()
            declaredEdgesNeedLayout = true
        }
    }

    public func edgeSlack(of scroll: Element) -> (top: LoomEdgeSlack, bottom: LoomEdgeSlack) {
        scroll.edgeSlack
    }

    public func holdEdge(_ edge: LoomScrollEdge, displacement: CGFloat, movesContent: Bool, in scroll: Element) {
        let top = edge == .top
        guard scroll.kind == .scroll, !scroll.edgeOpen(top: top), displacement.isFinite else { return }
        let displacement = max(0, displacement)
        let previousDisplacement = scroll.edgeDisplacement(top: top)
        guard displacement != previousDisplacement else { return }
        let previousEdge = scroll.extendedEdgeOffset(top: top)
        let offset = scroll.scrollOffset.y
        scroll.setEdgeDisplacement(displacement, top: top)
        let nextEdge = scroll.extendedEdgeOffset(top: top)
        if movesContent, abs(offset - previousEdge) <= 0.5 {
            scroll.scrollOffset.y = nextEdge
        }
        if scroll.scrollOffset.y != scroll.clampToDeclaredEdges(scroll.scrollOffset.y) {
            scroll.elasticOffsets = true
        }
        if !top, scroll.scrollOffset.y < nextEdge - 0.5 { scroll.sticksToBottom = false }
        guard scroll.rendered, let layer = scroll.renderObject as? ScrollLayer,
              renderer.scrolls[ObjectIdentifier(scroll)] === scroll else { return }
        if offset != scroll.scrollOffset.y { applyScroll(scroll, preservingOffset: true) }
        layerScroll?.rebaseGlide(scroll, layer)
        guard !movesContent, displacement < previousDisplacement,
              top ? offset < nextEdge : offset > nextEdge,
              layer.glideTrack == nil, layer.programmaticScroll == nil,
              layerScroll?.glide.owned != true, layerScroll?.tracking != true,
              layerScroll?.knobDrag == nil else { return }
        #if os(iOS)
        if let motion = layerScroll, motion.latched === scroll, motion.state(scroll).touchDrag != nil { return }
        #endif
        layerScrollMotion.startPhysicsGlide(scroll, velocity: 0)
    }

    public func edgeDisplacement(of scroll: Element, at edge: LoomScrollEdge) -> CGFloat {
        scroll.edgeDisplacement(top: edge == .top)
    }
}
