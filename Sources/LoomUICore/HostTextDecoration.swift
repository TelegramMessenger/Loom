import Foundation
import LoomGeometry

public struct LoomHostTextDecoration {
    public enum Pass {
        case full
        case glyphsOnly
    }

    public struct SelectionGeometry {
        package let paintX: (Int, CGPoint) -> CGFloat
        package let dragX: (Int) -> CGFloat
        package let constrainsLeadingEdge: (Int) -> Bool

        public init(paintX: @escaping (Int, CGPoint) -> CGFloat, dragX: @escaping (Int) -> CGFloat,
                    constrainsLeadingEdge: @escaping (Int) -> Bool) {
            self.paintX = paintX
            self.dragX = dragX
            self.constrainsLeadingEdge = constrainsLeadingEdge
        }
    }

    public let bounds: CGRect
    public let cost: Int
    package let selectionGeometry: SelectionGeometry?
    package let drawsLiveWithConcealedSpoilers: Bool
    package let clipsGlyphsToSelection: Bool
    package let draw: (LoomCGContext, Pass, () -> Void) -> Void

    public init(bounds: CGRect, cost: Int = 1024, selectionGeometry: SelectionGeometry? = nil,
                drawsLiveWithConcealedSpoilers: Bool = false, draw: @escaping (LoomCGContext, Pass, () -> Void) -> Void) {
        self.init(bounds: bounds, cost: cost, selectionGeometry: selectionGeometry, drawsLiveWithConcealedSpoilers: drawsLiveWithConcealedSpoilers,
                  clipsGlyphsToSelection: false, draw: draw)
    }

    public init(bounds: CGRect, cost: Int = 1024, selectionGeometry: SelectionGeometry? = nil,
                drawsLiveWithConcealedSpoilers: Bool = false, clipsGlyphsToSelection: Bool,
                draw: @escaping (LoomCGContext, Pass, () -> Void) -> Void) {
        self.bounds = bounds
        self.cost = max(0, cost)
        self.selectionGeometry = selectionGeometry
        self.drawsLiveWithConcealedSpoilers = drawsLiveWithConcealedSpoilers
        self.clipsGlyphsToSelection = clipsGlyphsToSelection
        self.draw = draw
    }
}
