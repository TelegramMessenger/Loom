import CoreGraphics

public enum LoomScrollEdge: Equatable {
    case top, bottom
}

struct LoomAttachmentSolve: Equatable {
    private let bandTop: CGFloat
    private let bottomY: CGFloat
    private let edge: LoomScrollEdge
    private let floating: Bool
    private let viewportAnchor: CGFloat

    init(bandTop: CGFloat, bandBottom: CGFloat, height: CGFloat, edge: LoomScrollEdge, floating: Bool,
         viewportHeight: CGFloat, insetTop: CGFloat, insetBottom: CGFloat) {
        self.bandTop = bandTop
        self.bottomY = bandBottom - height
        self.edge = edge
        self.floating = floating
        self.viewportAnchor = edge == .top ? insetTop : viewportHeight - insetBottom - height
    }

    static func trimmedTop(offsets: [CGFloat], members: ClosedRange<Int>, ordered: Bool, trim: (Int) -> CGFloat) -> CGFloat {
        let first = members.lowerBound
        var top = offsets[first] + trim(first)
        for index in members.dropFirst() {
            let edge = offsets[index]
            if ordered, edge >= top { break }
            top = min(top, edge + trim(index))
        }
        return top
    }

    func y(atOffset offset: CGFloat) -> CGFloat {
        guard floating else { return edge == .top ? bandTop : bottomY }
        let anchor = offset + viewportAnchor
        switch edge {
        case .top:
            return min(max(anchor, bandTop), bottomY)
        case .bottom:
            return max(min(anchor, bottomY), bandTop)
        }
    }

    func distance(atOffset offset: CGFloat) -> CGFloat {
        let y = y(atOffset: offset)
        return edge == .top ? y - bandTop : bottomY - y
    }

    var lowBreakpoint: CGFloat? {
        floating ? bandTop - viewportAnchor : nil
    }

    var highBreakpoint: CGFloat? {
        floating ? bottomY - viewportAnchor : nil
    }

    func composed(offsets: [CGFloat], reference: CGFloat) -> [CGFloat] {
        let referenceY = y(atOffset: reference)
        return offsets.map { y(atOffset: $0) - referenceY }
    }
}
