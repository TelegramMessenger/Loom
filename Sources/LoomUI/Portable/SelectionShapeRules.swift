import Foundation
import LoomCore
import LoomGeometry

public enum LoomSelectionShape {
    public static func radius(lineHeight: CGFloat) -> CGFloat {
        LoomSelectionShapeModel.radius(lineHeight: lineHeight)
    }

    public static func groups(_ rects: [CGRect], minWidth: CGFloat = 2) -> [[CGRect]] {
        LoomSelectionShapeModel.groups(rects, minWidth: minWidth)
    }

    static func outline(_ group: [CGRect]) -> [CGPoint] {
        LoomSelectionShapeModel.outline(group)
    }

    public static func lineRects(_ lines: [(frame: CGRect, flush: CGFloat)], width: CGFloat, join: CGFloat,
                                 padding: (side: CGFloat, top: CGFloat, bottom: CGFloat) = (0, 0, 0)) -> [CGRect] {
        LoomSelectionShapeModel.lineRects(lines, width: width, join: join, padding: padding)
    }
}
