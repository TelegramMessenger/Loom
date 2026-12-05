import Foundation
import LoomCore

public enum LoomTransactionAnchor: Equatable {
    case automatic
    case none
    case edge(LoomScrollEdge)
    case row(key: Value, offsetFromInsetEdge: CGFloat, edge: LoomScrollEdge)
}

public struct LoomAnchoredInsets: Equatable {
    public var top: CGFloat
    public var bottom: CGFloat

    public init(top: CGFloat, bottom: CGFloat) {
        self.top = top
        self.bottom = bottom
    }
}

public enum LoomAnchoredTransition: Equatable {
    case immediate
    case animated(duration: Double, curve: LoomCurve?)
}

struct LoomTransactionHold {
    let scroll: Element
    let anchor: LoomTransactionAnchor
    let offset: CGFloat
    let insets: LoomAnchoredInsets?
    let referenceInsets: LoomAnchoredInsets?
    var index: Int?
}

extension LoomView {
    public func applyAnchored(in scroll: Element,
                              anchor: LoomTransactionAnchor,
                              insets: LoomAnchoredInsets? = nil,
                              compensatesInsets: Bool = true,
                              transition: LoomAnchoredTransition = .immediate,
                              update: () -> Void) {
        dispatchPrecondition(condition: .onQueue(.main))
        let reference = compensatesInsets ? nil : LoomAnchoredInsets(top: scroll.contentInsetTop, bottom: scroll.contentInsetBottom)
        let usableInsets = insets.flatMap { $0.top.isFinite && $0.bottom.isFinite ? $0 : nil }
        let hold = LoomTransactionHold(scroll: scroll, anchor: anchor, offset: scroll.scrollOffset.y,
                                       insets: usableInsets, referenceInsets: reference)
        stageAnchoredUpdate(hold, transition: transition, changes: update)
    }

    func setDeclaredEdges(top: Bool, bottom: Bool, in scroll: Element) {
        let previous = declaredEdges(of: scroll)
        guard scroll.kind == .scroll, previous.top != top || previous.bottom != bottom else { return }
        scroll.setOpenEdges(top: !top, bottom: !bottom)
        declaredEdgesNeedLayout = true
    }

    func declaredEdges(of scroll: Element) -> (top: Bool, bottom: Bool) {
        (!scroll.edgeOpen(top: true), !scroll.edgeOpen(top: false))
    }

    @discardableResult
    func applyTransactionHolds() -> Bool {
        var moved = false
        for (identity, hold) in transactionAnchors {
            let scroll = hold.scroll
            let target: CGFloat
            switch hold.anchor {
            case .automatic:
                continue
            case .none:
                target = scroll.clampToDeclaredEdges(hold.offset)
            case .edge(.top):
                target = 0
            case .edge(.bottom):
                target = scroll.maxScrollOffset
            case let .row(key, distance, edge):
                var position: CGFloat?
                for list in runtime.lazyForEaches {
                    guard let (owner, top) = verticalListTop(list), owner === scroll,
                          let index = runtime.lazyIndex(of: key, in: list, hint: hold.index),
                          list.rowOffsets.indices.contains(index), list.rowHeightList.indices.contains(index) else { continue }
                    transactionAnchors[identity]?.index = index
                    if let row = list.lazyRows?[index] { settleAnchors[identity] = row }
                    switch edge {
                    case .top:
                        position = top + list.rowOffsets[index] - (hold.referenceInsets?.top ?? scroll.contentInsetTop) - distance
                    case .bottom:
                        position = top + list.rowOffsets[index] + list.rowHeightList[index] - scroll.frame.height
                            + (hold.referenceInsets?.bottom ?? scroll.contentInsetBottom) + distance
                    }
                    break
                }
                guard let position else { continue }
                target = scroll.clampToDeclaredEdges(position.isFinite ? position : hold.offset)
            }
            if target != scroll.scrollOffset.y {
                setAnchoredOffset(scroll, target)
                moved = true
            }
            switch hold.anchor {
            case .none, .edge(.top): scroll.sticksToBottom = false
            case .edge(.bottom): scroll.sticksToBottom = true
            case .automatic, .row: break
            }
        }
        return moved
    }

    func realizeTransactionWitness(in list: Element, scroll: Element) -> Bool {
        guard let hold = transactionAnchors[ObjectIdentifier(scroll)], case let .row(key, _, _) = hold.anchor,
              let index = runtime.lazyIndex(of: key, in: list, hint: hold.index),
              !list.isLazyRowRealized(index) else { return false }
        return runtime.realize(list, row: index) != nil
    }
}
