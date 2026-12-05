import LoomCore
import LoomPlatform

public struct LoomInsertedBlock: Equatable {
    public var keys: [Value]
    public var edge: LoomScrollEdge
    public var fades: Bool

    public init(keys: [Value], edge: LoomScrollEdge, fades: Bool) {
        self.keys = keys
        self.edge = edge
        self.fades = fades
    }
}

extension LoomAnchoredPass {
    var animatesBlock: Bool {
        block != nil && (transitionCurve != nil || motion?.plays == true)
    }
}

extension LoomView {
    func animateAnchoredBlock(_ pass: LoomAnchoredPass) {
        if pass.outcome.motion != .none {
            for row in pass.entering {
                for layer in anchoredRowLayers(row) {
                    pass.animate(layer, key: LoomKeyedRowGhost.entranceKey, path: "opacity", from: 0, to: CGFloat(layer.opacity))
                }
            }
        }
        guard pass.animatesBlock, pass.fullReplace == nil, let block = pass.block else { return }
        var height: CGFloat = 0
        var rows: [Element] = []
        for key in Set(block.keys) {
            guard let row = anchoredRow(key, in: pass.scroll) else { continue }
            height += row.frame.height
            if let element = row.element { rows.append(element) }
        }
        guard height.isFinite, height > 0 else { return }
        let start = block.edge == .bottom ? height : -height
        let scrollLayer = pass.scroll.renderObject as? ScrollLayer
        let viewportCorrection = pass.hasViewportTrack ? scrollLayer?.programmaticScroll?.initialCorrection ?? 0 : 0
        func carriesViewport(_ layer: CALayer) -> Bool {
            guard viewportCorrection != 0, let scrollLayer else { return false }
            var ancestor: CALayer? = layer
            while let current = ancestor {
                if current === scrollLayer.content || current === scrollLayer.mirror { return true }
                ancestor = current.superlayer
            }
            return false
        }
        for row in rows {
            for layer in anchoredRowLayers(row) {
                let offset = carriesViewport(layer) ? start - viewportCorrection : start
                pass.animate(layer, key: "loom.block.position", path: "position", from: offset, to: 0)
                if block.fades {
                    pass.animate(layer, key: "loom.block.opacity", path: "opacity", from: 0, to: CGFloat(layer.opacity))
                }
            }
        }
    }

    private func anchoredRowLayers(_ row: Element) -> [CALayer] {
        var result: [CALayer] = []
        func visit(_ element: Element, carriesLayer: Bool) {
            guard element.attachmentSpec == nil else { return }
            let layer = element.renderObject as? CALayer
            if !carriesLayer, let layer, layer.superlayer != nil { result.append(layer) }
            if let view = nativeControl(for: element)?.view,
               let backing = view.backingLayer ?? {
                   view.wantsLayer = true
                   return view.backingLayer
               }(), backing.superlayer != nil { result.append(backing) }
            for child in element.children { visit(child, carriesLayer: carriesLayer || layer?.superlayer != nil) }
        }
        visit(row, carriesLayer: false)
        return result
    }
}
