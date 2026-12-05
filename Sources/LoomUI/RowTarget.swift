import LoomCore
import LoomPlatform

public struct LoomRowPlacementContext {
    public let key: Value
    public let rowHeight: CGFloat
    public let viewportHeight: CGFloat
    public let insets: LoomAnchoredInsets
    public let presentedFrame: CGRect?
    public let contentBelow: CGFloat
    public let natives: [LoomNativeControl]
}

public enum LoomRowPlacement: Equatable { case distance(CGFloat), edge(LoomScrollEdge) }
public enum LoomBeyondEdge: Equatable { case clamp, slack(retiring: Bool) }

public struct LoomRowTarget {
    let key: Value
    let edge: LoomScrollEdge
    let beyondEdge: LoomBeyondEdge
    let passive: Bool
    let place: (LoomRowPlacementContext) -> LoomRowPlacement

    public init(key: Value, edge: LoomScrollEdge, beyondEdge: LoomBeyondEdge = .clamp,
                passive: Bool = false,
                place: @escaping (LoomRowPlacementContext) -> LoomRowPlacement) {
        self.key = key
        self.edge = edge
        self.beyondEdge = beyondEdge
        self.passive = passive
        self.place = place
    }
}

struct LoomAnchoredRow {
    let list: Element
    let index: Int
    let frame: CGRect

    var element: Element? { list.lazyRows?[index] }
}

extension LoomView {
    func anchoredRow(_ key: Value, in scroll: Element, hint: Int? = nil) -> LoomAnchoredRow? {
        for list in runtime.lazyForEaches {
            guard let (owner, top) = verticalListTop(list), owner === scroll,
                  let index = runtime.lazyIndex(of: key, in: list, hint: hint),
                  list.rowOffsets.indices.contains(index), list.rowHeightList.indices.contains(index) else { continue }
            let h = list.rowHeightList[index]
            let height = LayoutEngine.measured(h) ? abs(h) : list.rowHeightEstimate
            var x = list.layoutParent?.style.padding.leading ?? 0
            var ancestor = list.layoutParent
            while let current = ancestor, current !== scroll {
                x += current.frame.minX
                ancestor = current.layoutParent
            }
            let width = list.layoutParent.map { max(0, $0.frame.width - $0.style.padding.horizontal) } ?? list.frame.width
            return LoomAnchoredRow(list: list, index: index, frame: CGRect(x: x, y: top + list.rowOffsets[index], width: width, height: height))
        }
        return nil
    }

    func placeRowTarget(_ target: LoomRowTarget, in hold: LoomTransactionHold, identity: ObjectIdentifier) -> CGFloat? {
        let scroll = hold.scroll
        guard let pass = hold.pass else { return nil }
        pass.targetScreenY = nil
        pass.targetUsesEdge = nil
        pass.clampedAt = nil
        guard let measured = anchoredRow(target.key, in: scroll, hint: hold.index),
              LayoutEngine.measured(measured.list.rowHeightList[measured.index]), let row = measured.element else { return nil }
        transactionAnchors[identity]?.index = measured.index
        settleAnchors[identity] = row
        let insets = LoomAnchoredInsets(top: scroll.contentInsetTop, bottom: scroll.contentInsetBottom)
        let context = LoomRowPlacementContext(key: target.key, rowHeight: measured.frame.height, viewportHeight: scroll.frame.height,
                                              insets: insets, presentedFrame: pass.previousPresentedFrame,
                                              contentBelow: max(0, scroll.contentSize.height - insets.bottom - measured.frame.maxY),
                                              natives: placementNatives(in: row))
        let placementInsets = hold.referenceInsets ?? insets
        switch target.place(context) {
        case let .edge(edge):
            pass.targetUsesEdge = edge
            return scroll.extendedEdgeOffset(top: edge == .top)
        case let .distance(distance):
            guard distance.isFinite else { return nil }
            let point = target.edge == .top ? measured.frame.minY : measured.frame.maxY
            let line = target.edge == .top ? placementInsets.top + distance : scroll.frame.height - placementInsets.bottom - distance
            let requested = point - line
            guard requested.isFinite else { return nil }
            let bounded = scroll.clampToDeclaredEdges(requested)
            var offset = requested
            if requested != bounded {
                let top = requested < bounded
                switch target.beyondEdge {
                case .clamp:
                    pass.clampedAt = top ? .top : .bottom
                    offset = bounded
                case let .slack(retiring):
                    var slack = scroll.edgeSlack
                    let amount = abs(requested - bounded)
                    var edge = top ? slack.top : slack.bottom
                    if retiring { edge.retiring += amount }
                    else { edge.persistent += amount }
                    if top { slack.top = edge }
                    else { slack.bottom = edge }
                    scroll.setEdgeSlack(slack.top, slack.bottom)
                }
            }
            pass.targetScreenY = point - offset
            return offset
        }
    }
}
