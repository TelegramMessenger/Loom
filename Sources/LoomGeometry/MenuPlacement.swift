import Foundation

public enum LoomMenuPlacement {
    package static let inset: CGFloat = 20
    package static let topPanelOverlap: CGFloat = 40
    package static let topPanelDrop: CGFloat = 25

    public static func fit(_ at: CGFloat, length: CGFloat, limit: CGFloat, margin: CGFloat = 0) -> CGFloat {
        max(margin, at + length <= limit - margin ? at : at - length >= margin ? at - length : limit - length - margin)
    }

    public static func clamp(_ origin: CGPoint, size: CGSize, in bounds: CGSize, margin: CGFloat = 0) -> CGPoint {
        CGPoint(x: max(margin, min(bounds.width - size.width - margin, origin.x)),
                y: max(margin, min(bounds.height - size.height - margin, origin.y)))
    }

    public static func horizontal(_ offset: CGFloat, width: CGFloat, in rect: CGRect, rightToLeft: Bool) -> CGFloat {
        rightToLeft ? rect.maxX - offset - width : rect.minX + offset
    }

    public static func hostRootOrigin(at point: CGPoint, size: CGSize, in bounds: CGSize, margin: CGFloat, rightToLeft: Bool,
                                      covered: CGRect? = nil, selectedRowOffsetY: CGFloat? = nil,
                                      anchor: CGRect? = nil, anchorX: CGFloat = 0, anchorY: CGFloat = 0) -> CGPoint {
        if let covered {
            let x = (rightToLeft ? covered.maxX - size.width : covered.minX)
            let y = covered.midY - (selectedRowOffsetY ?? 0)
            return clamp(CGPoint(x: x, y: y), size: size, in: bounds, margin: margin)
        }
        if let anchor {
            let x = rightToLeft ? anchor.maxX - anchorX : anchor.minX + anchorX - size.width
            return clamp(CGPoint(x: x, y: anchor.minY + anchorY), size: size, in: bounds, margin: margin)
        }
        let x = rightToLeft && point.x - size.width >= margin ? point.x - size.width : fit(point.x, length: size.width, limit: bounds.width, margin: margin)
        return clamp(CGPoint(x: x, y: point.y), size: size, in: bounds, margin: margin)
    }

    public static func hostSubmenuOrigin(item: CGRect, size: CGSize, in bounds: CGSize, overlap: CGFloat, margin: CGFloat, rightToLeft: Bool) -> CGPoint {
        let after = item.maxX - overlap, before = item.minX + overlap - size.width
        let fitsAfter = after + size.width <= bounds.width - margin, fitsBefore = before >= margin
        let x = rightToLeft ? (fitsBefore || !fitsAfter ? before : after) : (fitsAfter || !fitsBefore ? after : before)
        return clamp(CGPoint(x: x, y: item.minY + inset - item.height), size: size, in: bounds, margin: margin)
    }

    public static func hostUpdatedOrigin(previous: CGRect, size: CGSize, in bounds: CGSize, margin: CGFloat, rightToLeft: Bool) -> CGPoint {
        clamp(CGPoint(x: rightToLeft ? previous.maxX - size.width : previous.minX, y: previous.minY), size: size, in: bounds, margin: margin)
    }

    public static func revealScroll(rowTop: CGFloat, rowHeight: CGFloat, inset: CGFloat, pageHeight: CGFloat, overflow: CGFloat, current: CGFloat) -> CGFloat {
        max(0, min(overflow, rowTop < current + inset ? rowTop - inset : max(current, rowTop + rowHeight + inset - pageHeight)))
    }

    package static func rootFrame(trigger: CGPoint, button: CGRect?, size: CGSize, bottomAnchor: Bool, rtl: Bool) -> CGRect {
        let origin = button.map { CGPoint(x: $0.minX, y: $0.minY - 5) } ?? trigger
        let x = rtl ? (button?.maxX ?? trigger.x) + 18 - size.width : origin.x - 18
        var y = origin.y - size.height + inset
        if bottomAnchor { y += size.height - 2 * inset }
        return CGRect(x: x, y: y, width: size.width, height: size.height)
    }

    package static func submenuFrame(item: CGRect, itemSize: CGSize, size: CGSize, rtl: Bool) -> CGRect {
        let x = rtl ? item.minX + 25 - size.width : item.minX + itemSize.width - 5 - inset
        let y = item.maxY + itemSize.height - size.height
        return CGRect(x: x, y: y, width: size.width, height: size.height)
    }

    package static func adjusted(_ rect: CGRect, visible: CGRect, fullScreen: Bool, parent: CGRect?, rtl: Bool) -> CGRect {
        var rect = rect
        if rect.minY < visible.minY {
            rect.origin.y = visible.minY
        } else if rect.maxY > visible.maxY, !fullScreen {
            rect.origin.y = visible.maxY - rect.height
        }
        if rect.minX < visible.minX {
            if let parent {
                rect.origin.x = parent.maxX - 2 * inset
            } else if rtl {
                rect.origin.x = rect.minX + rect.width - 2 * inset
            } else {
                rect.origin.x = visible.minX + 2 * inset
            }
        } else if rect.maxX > visible.maxX {
            if let parent {
                rect.origin.x = parent.minX - rect.width + 2 * inset + 5
            } else {
                rect.origin.x = rect.minX - rect.width + 2 * inset
            }
        }
        return rect
    }

    package static func anchor(rect: CGRect, cursor: CGPoint, button: CGRect?) -> CGPoint {
        let panel = rect.insetBy(dx: inset, dy: inset)
        let source = button.map { CGPoint(x: $0.midX, y: panel.midY <= $0.midY ? $0.minY : $0.maxY) } ?? cursor
        return CGPoint(x: min(max(source.x - panel.minX, 0), panel.width), y: min(max(source.y - panel.minY, 0), panel.height))
    }

    package static func submenuAnchor(rect: CGRect, item: CGRect, panel: CGRect) -> CGPoint {
        let x: CGFloat = rect.midX >= item.midX ? 0 : panel.width
        let y = min(max(item.midY - rect.minY - panel.minY, 0), panel.height)
        return CGPoint(x: x, y: y)
    }

    package static func topPanelFrame(menu: CGRect, size: CGSize, extra: CGFloat, alignsToOuterFrame: Bool) -> CGRect {
        CGRect(x: menu.maxX - size.width + topPanelOverlap - (alignsToOuterFrame ? 0 : inset),
               y: menu.maxY - topPanelDrop - extra, width: size.width, height: size.height + extra)
    }

    package static func topPanelAnchor(menu: CGRect, frame: CGRect, cursor: CGPoint) -> CGPoint {
        CGPoint(x: min(max(cursor.x - frame.minX, 0), frame.width), y: frame.minY >= menu.maxY - topPanelOverlap ? 0 : frame.height)
    }

    package static func appearanceOrigin(anchor: CGPoint, bounds: CGRect, anchorPoint: CGPoint, flipped: Bool) -> CGPoint {
        let x = min(max(anchor.x, 0), bounds.width)
        let y = min(max(flipped ? bounds.height - anchor.y : anchor.y, 0), bounds.height)
        return CGPoint(x: x - bounds.width * anchorPoint.x, y: y - bounds.height * anchorPoint.y)
    }

    package static func resizedFrame(_ frame: CGRect, content: CGSize) -> CGRect {
        CGRect(x: frame.minX, y: frame.maxY - content.height - inset * 2,
               width: content.width + inset * 2, height: content.height + inset * 2)
    }

    package static func constrained(_ rect: CGRect, to visible: CGRect, topPanel: Bool) -> CGRect {
        var rect = rect
        if rect.maxX > visible.maxX { rect.origin.x = visible.maxX - rect.width }
        if rect.minX < visible.minX { rect.origin.x = visible.minX }
        if !topPanel, rect.minY < visible.minY { rect.origin.y = visible.minY }
        if rect.maxY > visible.maxY { rect.origin.y = visible.maxY - rect.height }
        return rect
    }
}
